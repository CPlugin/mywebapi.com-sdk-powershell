using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

// Args: <spec-path> <output-root>  (output-root = src/MyWebApi)
string specPath = args.Length > 0 ? args[0] : "spec/v2.json";
string outRoot  = args.Length > 1 ? args[1] : "src/MyWebApi";

var verbMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) {
    ["get"] = "Get", ["post"] = "Invoke", ["patch"] = "Update", ["put"] = "Set", ["delete"] = "Remove",
};
// PowerShell reserves these common-parameter names (several come from SupportsShouldProcess,
// which every mutating cmdlet declares). A query param whose PascalCased name collides -- e.g.
// "confirm" on SrvRestart colliding with -Confirm -- gets a "Query" suffix on the cmdlet
// parameter only; the wire key sent to the API stays the original OpenAPI name.
var reservedParamNames = new HashSet<string>(StringComparer.Ordinal) {
    "Confirm", "Verbose", "Debug", "WhatIf", "ErrorAction", "WarningAction", "InformationAction",
    "ErrorVariable", "WarningVariable", "InformationVariable", "OutVariable", "OutBuffer",
    "PipelineVariable", "ProgressAction",
};
// HTTP methods OpenAPI allows in a path item that we intentionally do not map to a cmdlet verb.
// Anything else under a path item (e.g. a shared "parameters" array) is not an HTTP method at all
// and must stay silent -- only genuine-but-unmapped *operations* get a warning ("no silent drops").
// Parameters every generated cmdlet declares itself. A query param whose PascalCased name would
// collide with one of these gets the same "Query" suffix as a reserved common-parameter name.
var generatorOwnedParamNames = new HashSet<string>(StringComparer.Ordinal) {
    "Connection", "TradePlatform", "All", "Body", "CacheId", "CacheTimeout", "IdempotencyKey", "RequestTimeout", "Mt4TextEncoding",
};
// Header through which the server takes a per-request timeout (seconds). The spec documents it,
// with the operation's default and the accepted range, on every trade-platform operation.
const string requestTimeoutHeader = "X-Request-Timeout";
// Header through which an MT4 v2 call names the text encoding of its 8-bit strings. Only the operations
// that document it get the -Mt4TextEncoding parameter and the session default; MT5 and v1 never do.
const string mt4TextEncodingHeader = "X-MT4-Text-Encoding";
var knownUnmappedMethods = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "head", "options", "trace" };

using var doc = JsonDocument.Parse(File.ReadAllText(specPath));
var paths = doc.RootElement.GetProperty("paths");
var exported = new List<string>();
int emitted = 0;
int warnings = 0;

// * Pass 1: collect every mappable operation before naming anything. A handful of routes share
//   an action segment between a "bare" variant and a variant with one extra trailing path
//   parameter (e.g. TradesGet vs. TradesGet/{ticket}) -- both are real, distinct operations and
//   each needs its own cmdlet/file. Naming them correctly requires seeing the whole group at once
//   (see pass 2) rather than reacting to whichever happens to appear first/second in the spec.
var collected = new List<(string Route, string Method, string Verb, string Platform, string Action,
    List<string> PathParams, JsonElement Op, string BaseName)>();

foreach (var pathProp in paths.EnumerateObject())
{
    string route = pathProp.Name;
    foreach (var methodProp in pathProp.Value.EnumerateObject())
    {
        string method = methodProp.Name;
        if (!verbMap.TryGetValue(method, out var verb))
        {
            // * No silent drops: warn on any recognizable-but-unmapped HTTP operation so a future
            //   PUT/DELETE/etc. added to the spec doesn't vanish from the generated module unnoticed.
            //   Non-method path-item keys (e.g. "parameters") are not operations and stay silent.
            if (knownUnmappedMethods.Contains(method) || methodProp.Value.ValueKind == JsonValueKind.Object)
            {
                Console.Error.WriteLine($"warning: unmapped HTTP method '{method}' on '{route}' -- no cmdlet generated");
                warnings++;
            }
            continue;
        }
        var op = methodProp.Value;

        string platform = route.Contains("/MT5/") ? "MT5" : "MT4";
        var segs = route.Split('/', StringSplitOptions.RemoveEmptyEntries)
                        .Where(s => !s.StartsWith('{')).ToArray();
        string action = segs[^1];

        // Path parameters -> mandatory string params (except tradePlatform, which is optional w/ fallback).
        var pathParams = Regex.Matches(route, "{(.*?)}")
            .Select(m => m.Groups[1].Value).ToList();

        string baseName = $"{verb}-{platform}{action}";
        collected.Add((route, method, verb, platform, action, pathParams, op, baseName));
    }
}

// * Pass 2: assign final, unique cmdlet names. Within a colliding group, the variant with the
//   fewest path parameters (typically just {tradePlatform} -- a bulk/list-style operation) keeps
//   the plain name; the more specific variant(s) get "By<ExtraParam>" appended, using whichever
//   path parameter(s) the plain variant doesn't have. This mirrors literal action names already
//   present in the spec (e.g. TradesGetByLogin, TradesGetBySymbol) instead of an arbitrary suffix
//   that depends on JSON document order.
var finalNames = new Dictionary<int, string>();
foreach (var group in collected.Select((entry, idx) => (entry, idx)).GroupBy(x => x.entry.BaseName))
{
    var members = group.OrderBy(x => x.entry.PathParams.Count).ToList();
    var basePathParams = members[0].entry.PathParams;
    for (int i = 0; i < members.Count; i++)
    {
        var (entry, idx) = members[i];
        if (i == 0) { finalNames[idx] = entry.BaseName; continue; }

        var extraParams = entry.PathParams.Except(basePathParams).ToList();
        string candidate = extraParams.Count > 0
            ? $"{entry.BaseName}By{string.Concat(extraParams.Select(Pascal))}"
            : $"{entry.BaseName}{i + 1}";
        if (finalNames.Values.Contains(candidate))
        {
            Console.Error.WriteLine($"warning: could not disambiguate duplicate cmdlet name '{entry.BaseName}' for '{entry.Route}' -- skipping");
            warnings++;
            continue;
        }
        finalNames[idx] = candidate;
    }
}

for (int idx = 0; idx < collected.Count; idx++)
{
    if (!finalNames.TryGetValue(idx, out var funcName)) continue; // dropped: unresolvable duplicate (warned above)
    var (route, method, verb, platform, action, pathParams, op, _) = collected[idx];

    {
        bool isMutating = method is "post" or "patch" or "put" or "delete";
        var tags = op.TryGetProperty("tags", out var t) && t.ValueKind == JsonValueKind.Array
            ? t.EnumerateArray().Select(x => x.GetString() ?? "").ToArray() : Array.Empty<string>();
        bool destructive = tags.Any(x => x.Contains("(destructive)"));
        string summary = op.TryGetProperty("summary", out var s) ? (s.GetString() ?? "") : "";
        var timeout = ReadRequestTimeout(op);
        var mt4Encoding = ReadHeaderDescription(op, mt4TextEncodingHeader);
        var body = ReadRequestBody(op);

        var sb = new StringBuilder();
        sb.AppendLine($"function {funcName} {{");
        sb.AppendLine("    <#");
        sb.AppendLine($"    .SYNOPSIS");
        sb.AppendLine($"        {EscapeHelp(string.IsNullOrWhiteSpace(summary) ? funcName : summary)}");
        if (isMutating)
        {
            sb.AppendLine("    .PARAMETER Body");
            sb.AppendLine(body.Description is { Length: > 0 } bodyDesc
                ? $"        {EscapeHelp(bodyDesc)}"
                : "        Request body, sent as JSON.");
            sb.AppendLine(body.IsObject
                ? "        Pass a hashtable or [pscustomobject]; it is sent as a JSON object."
                : "        Pass any value that ConvertTo-Json can serialize (a hashtable or [pscustomobject] for an object).");
        }
        if (mt4Encoding is not null)
        {
            sb.AppendLine("    .PARAMETER Mt4TextEncoding");
            sb.AppendLine("        Text encoding of the 8-bit strings this call reads and writes, for example windows-1251 or utf-8, sent as the X-MT4-Text-Encoding header.");
            sb.AppendLine("        Overrides the session default set with Connect-MyWebApi -Mt4TextEncoding. Omitted everywhere, the trade platform connection's configured encoding is used.");
            sb.AppendLine("        The choice applies to this call only, in both directions (answer and request strings). The name is not checked by the module: an empty or unsupported name (UTF-16 and UTF-32 included) is refused by the server with the Validation error, and nothing falls back to another encoding.");
            sb.AppendLine("        The header is part of the Idempotency-Key fingerprint: the same -IdempotencyKey with another encoding is refused as a Conflict.");
        }
        sb.AppendLine("    .PARAMETER RequestTimeout");
        sb.AppendLine($"        How long the server waits for the trading platform, in seconds ({Num(timeout.Min)}-{Num(timeout.Max)}).");
        sb.AppendLine(timeout.Default is { } defaultSeconds
            ? $"        Default for this operation: {Num(defaultSeconds)} s{(timeout.Kind is { } kind ? $" ({kind})" : "")}."
            : "        Default: the server's default for this operation.");
        sb.AppendLine("        Overrides the session default set with Connect-MyWebApi -RequestTimeout.");
        // The server's own "Timeout:" sentence in the operation description wins over the header's
        // kind label. Many operations document both outcomes: X-Request-Outcome: not-started means
        // the call never reached the trade server and is safe to repeat, unknown means it had
        // started and may still complete or may have consumed what it read. Without that sentence
        // the server treats reads and reports as safe to repeat, everything else as an unknown
        // outcome; without a documented kind, fall back to the HTTP method.
        bool unknownOutcome = timeout.DocumentedUnknown
                              ?? (timeout.Kind is { } k ? !(k is "read" or "history or report") : isMutating);
        bool notStartedOutcome = timeout.DocumentedNotStarted;
        string timeoutHelp;
        if (unknownOutcome && notStartedOutcome)
            timeoutHelp = isMutating
                ? "        When the platform does not answer in time the error code is OutcomeUnknown for X-Request-Outcome: unknown (the change may still be applied: check the result or repeat with the same -IdempotencyKey instead of repeating blindly) and Timeout for X-Request-Outcome: not-started (the request never reached the platform, nothing was changed and it is safe to repeat)."
                : "        When the platform does not answer in time the error code is OutcomeUnknown for X-Request-Outcome: unknown (the operation may still be completed or may have consumed what it read: check the result before repeating it) and Timeout for X-Request-Outcome: not-started (nothing was changed and it is safe to repeat).";
        else if (unknownOutcome)
            timeoutHelp = isMutating
                ? "        When the platform does not answer in time the error code is OutcomeUnknown: the change may still be applied, so check the result or repeat with the same -IdempotencyKey instead of repeating blindly."
                : "        When the platform does not answer in time the error code is OutcomeUnknown: the operation may still be completed, so check the result before repeating it.";
        else
            timeoutHelp = "        When the platform does not answer in time the error code is Timeout: nothing was changed and the request is safe to repeat.";
        sb.AppendLine(timeoutHelp);
        sb.AppendLine("    #>");

        string cmdletBinding = isMutating
            ? (destructive ? "[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]"
                           : "[CmdletBinding(SupportsShouldProcess)]")
            : "[CmdletBinding()]";
        sb.AppendLine($"    {cmdletBinding}");

        // * Query params (op.parameters where in == "query"). Each becomes its own cmdlet
        //   parameter, PascalCased from the OpenAPI name; the ORIGINAL wire name is kept as the
        //   query key when the request is built below. A query parameter the specification marks
        //   required is Mandatory, so the caller learns about it at binding time instead of a
        //   server Validation error. Reserved cmdlet-parameter names (see reservedParamNames
        //   above) get a "Query" suffix so they don't collide with PowerShell's own common
        //   parameters.
        var queryParams = new List<(string WireName, string ParamName, string TypeAnnotation, bool IsSwitch, bool IsRequired)>();
        if (op.TryGetProperty("parameters", out var opParamsEl) && opParamsEl.ValueKind == JsonValueKind.Array)
        {
            foreach (var p in opParamsEl.EnumerateArray())
            {
                if (!p.TryGetProperty("in", out var inEl) || inEl.GetString() != "query") continue;
                string wireName = p.GetProperty("name").GetString() ?? "";
                var schema = p.TryGetProperty("schema", out var schemaEl) ? schemaEl : default;
                var (typeAnnotation, isSwitch) = MapQueryParamType(schema);
                bool isRequired = p.TryGetProperty("required", out var requiredEl) && requiredEl.ValueKind == JsonValueKind.True;
                string pascalName = Pascal(wireName);
                string paramName = reservedParamNames.Contains(pascalName) || generatorOwnedParamNames.Contains(pascalName)
                    ? pascalName + "Query" : pascalName;
                queryParams.Add((wireName, paramName, typeAnnotation, isSwitch, isRequired));
            }
        }
        // Cursor-paged endpoints (both "limit" and "cursor" query params) also get -All, which
        // tells Invoke-MyWebApiRequest to follow the cursor and return every page concatenated.
        bool isPaged = queryParams.Any(q => q.WireName == "limit") && queryParams.Any(q => q.WireName == "cursor");

        sb.AppendLine("    param(");
        var paramLines = new List<string>();
        paramLines.Add("        [Parameter()][object] $Connection");
        foreach (var pp in pathParams)
        {
            if (pp == "tradePlatform")
                paramLines.Add("        [Parameter()][string] $TradePlatform");
            else
                paramLines.Add($"        [Parameter(Mandatory)][string] ${Pascal(pp)}");
        }
        foreach (var q in queryParams)
        {
            string attribute = q.IsRequired ? "[Parameter(Mandatory)]" : "[Parameter()]";
            paramLines.Add($"        {attribute}{q.TypeAnnotation} ${q.ParamName}");
        }
        if (isPaged) paramLines.Add("        [Parameter()][switch] $All");
        // Body param for mutating ops.
        // * The spec's requestBody decides whether -Body is mandatory; an object schema (e.g. the
        //   JSON Merge Patch of the PATCH operations) only accepts a hashtable or [pscustomobject],
        //   so a scalar or an array is refused before anything is sent.
        if (isMutating)
        {
            string bodyAttr = body.Required ? "[Parameter(Mandatory)]" : "[Parameter()]";
            if (body.IsObject)
                bodyAttr += "[ValidateScript({ $_ -is [System.Collections.IDictionary] -or $_.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject] }, ErrorMessage = 'Body must be a hashtable or [pscustomobject] (a JSON object).')]";
            paramLines.Add($"        {bodyAttr}[object] $Body");
        }
        // Common params.
        paramLines.Add("        [Parameter()][Nullable[guid]] $CacheId");
        paramLines.Add("        [Parameter()][int] $CacheTimeout");
        paramLines.Add("        [Parameter()][string] $IdempotencyKey");
        paramLines.Add($"        [Parameter()][ValidateRange({Num(timeout.Min)}, {Num(timeout.Max)})][double] $RequestTimeout");
        if (mt4Encoding is not null) paramLines.Add("        [Parameter()][string] $Mt4TextEncoding");
        sb.AppendLine(string.Join(",\n", paramLines));
        sb.AppendLine("    )");

        // Build the runtime path with param substitution.
        string runtimePath = route;
        foreach (var pp in pathParams)
        {
            if (pp == "tradePlatform") continue; // handled by the pipeline
            runtimePath = runtimePath.Replace("{" + pp + "}", "$(" + $"[uri]::EscapeDataString([string]${Pascal(pp)})" + ")");
        }

        if (isMutating)
        {
            sb.AppendLine($"    if (-not $PSCmdlet.ShouldProcess('{platform}/{action}')) {{ return }}");
        }
        if (queryParams.Count > 0)
        {
            sb.AppendLine("    $q = @{}");
            foreach (var q in queryParams)
            {
                sb.AppendLine(q.IsSwitch
                    ? $"    if (${q.ParamName}) {{ $q['{q.WireName}'] = 'true' }}"
                    : $"    if ($PSBoundParameters.ContainsKey('{q.ParamName}')) {{ $q['{q.WireName}'] = ${q.ParamName} }}");
            }
        }
        sb.Append($"    $reqArgs = @{{ Method = '{verb switch { "Get" => "Get", "Invoke" => "Post", "Update" => "Patch", "Set" => "Put", "Remove" => "Delete", _ => "Get" }}'; ");
        sb.Append($"Path = \"{runtimePath}\"");
        if (pathParams.Contains("tradePlatform")) sb.Append("; TradePlatform = $TradePlatform");
        if (queryParams.Count > 0) sb.Append("; Query = $q");
        if (isMutating) sb.Append("; Body = $Body");
        if (timeout.Default is { } serverDefault) sb.Append($"; DefaultRequestTimeout = {Num(serverDefault)}");
        sb.AppendLine(" }");
        if (isPaged) sb.AppendLine("    if ($All) { $reqArgs.All = $true }");
        sb.AppendLine("    if ($PSBoundParameters.ContainsKey('CacheId')) { $reqArgs.CacheId = $CacheId }");
        sb.AppendLine("    if ($PSBoundParameters.ContainsKey('CacheTimeout')) { $reqArgs.CacheTimeout = $CacheTimeout }");
        sb.AppendLine("    if ($PSBoundParameters.ContainsKey('IdempotencyKey')) { $reqArgs.IdempotencyKey = $IdempotencyKey }");
        sb.AppendLine("    if ($PSBoundParameters.ContainsKey('RequestTimeout')) { $reqArgs.RequestTimeout = $RequestTimeout }");
        if (mt4Encoding is not null)
        {
            sb.AppendLine("    $reqArgs.AcceptsMt4TextEncoding = $true");
            sb.AppendLine("    if ($PSBoundParameters.ContainsKey('Mt4TextEncoding')) { $reqArgs.Mt4TextEncoding = $Mt4TextEncoding }");
        }
        sb.AppendLine("    Invoke-MyWebApiRequest -Connection $Connection @reqArgs");
        sb.AppendLine("}");

        string dir = Path.Combine(outRoot, "Public", platform);
        Directory.CreateDirectory(dir);
        // PSScriptAnalyzer (PSUseBOMForUnicodeEncodedFile) wants a BOM on any non-ASCII script.
        string text = sb.ToString();
        bool ascii = text.All(ch => ch < 128);
        File.WriteAllText(Path.Combine(dir, funcName + ".ps1"), text, ascii ? new UTF8Encoding(false) : new UTF8Encoding(true));
        exported.Add(funcName);
        emitted++;
    }
}

// Emit the export list for the manifest.
var exportList = "@(\n" + string.Join(",\n", exported.OrderBy(x => x).Select(x => $"    '{x}'")) + "\n)\n";
File.WriteAllText(Path.Combine(outRoot, "generated-exports.psd1"), exportList);
Console.WriteLine($"Generated {emitted} cmdlets.");
if (warnings > 0) Console.WriteLine($"({warnings} warning(s) -- see stderr)");

static string Pascal(string s) => string.IsNullOrEmpty(s) ? s : char.ToUpperInvariant(s[0]) + s[1..];
// Help text goes into comment-based help: keep "#>" from closing the block, and fold typographic
// punctuation to ASCII so generated files stay plain ASCII (no BOM needed, readable in any console).
static string EscapeHelp(string s)
{
    s = s.Replace("#>", "# >")
         .Replace('\u2014', '-').Replace('\u2013', '-')
         .Replace('\u2018', '\'').Replace('\u2019', '\'')
         .Replace('\u201C', '"').Replace('\u201D', '"')
         .Replace("\u2026", "...");
    return s;
}
// Reads the operation's requestBody: whether it is required, its description, and whether its
// JSON schema is an object (from any JSON media type, application/json preferred).
static (bool Required, bool IsObject, string? Description) ReadRequestBody(JsonElement op)
{
    if (!op.TryGetProperty("requestBody", out var rb) || rb.ValueKind != JsonValueKind.Object) return (false, false, null);
    bool required = rb.TryGetProperty("required", out var r) && r.ValueKind == JsonValueKind.True;
    string? description = rb.TryGetProperty("description", out var d) ? d.GetString() : null;
    bool isObject = false;
    if (rb.TryGetProperty("content", out var content) && content.ValueKind == JsonValueKind.Object)
    {
        var media = content.EnumerateObject()
            .Where(m => m.Name.Contains("json", StringComparison.OrdinalIgnoreCase))
            .OrderBy(m => m.Name == "application/json" ? 0 : 1)
            .FirstOrDefault();
        if (media.Value.ValueKind == JsonValueKind.Object
            && media.Value.TryGetProperty("schema", out var schema) && schema.ValueKind == JsonValueKind.Object)
            isObject = schema.TryGetProperty("type", out var t) && t.GetString() == "object";
    }
    return (required, isObject, description);
}

static string Num(double v) => v.ToString("0.###", CultureInfo.InvariantCulture);

// Returns the description of a header parameter the operation documents, or null when it does not.
static string? ReadHeaderDescription(JsonElement op, string headerName)
{
    if (!op.TryGetProperty("parameters", out var ps) || ps.ValueKind != JsonValueKind.Array) return null;
    foreach (var p in ps.EnumerateArray())
    {
        if (!p.TryGetProperty("in", out var inEl) || inEl.GetString() != "header") continue;
        if (!string.Equals(p.GetProperty("name").GetString(), headerName, StringComparison.OrdinalIgnoreCase)) continue;
        return p.TryGetProperty("description", out var d) ? (d.GetString() ?? "") : "";
    }
    return null;
}

// Reads the X-Request-Timeout header parameter the server documents on trade-platform operations:
// accepted range and this operation's default (seconds), plus the operation kind from its
// description ("... Default for this operation: 5 s (trade operation) ..."). The current spec
// annotates every operation; one it does not annotate still gets the parameter with the
// server-wide range 1-300 and no known default -- the server applies its own.
static (double Min, double Max, double? Default, string? Kind, bool? DocumentedUnknown, bool DocumentedNotStarted) ReadRequestTimeout(JsonElement op)
{
    double min = 1, max = 300;
    double? def = null;
    string? kind = null;
    if (op.TryGetProperty("parameters", out var ps) && ps.ValueKind == JsonValueKind.Array)
    {
        foreach (var p in ps.EnumerateArray())
        {
            if (!p.TryGetProperty("in", out var inEl) || inEl.GetString() != "header") continue;
            if (!string.Equals(p.GetProperty("name").GetString(), requestTimeoutHeader, StringComparison.OrdinalIgnoreCase)) continue;
            if (p.TryGetProperty("schema", out var schema) && schema.ValueKind == JsonValueKind.Object)
            {
                if (schema.TryGetProperty("minimum", out var mn) && mn.ValueKind == JsonValueKind.Number) min = mn.GetDouble();
                if (schema.TryGetProperty("maximum", out var mx) && mx.ValueKind == JsonValueKind.Number) max = mx.GetDouble();
                if (schema.TryGetProperty("default", out var d) && d.ValueKind == JsonValueKind.Number) def = d.GetDouble();
            }
            if (p.TryGetProperty("description", out var desc))
            {
                var m = Regex.Match(desc.GetString() ?? "", @"Default for this operation: [0-9.]+ s \(([^)]+)\)");
                if (m.Success) kind = m.Groups[1].Value;
            }
        }
    }
    // The operation description publishes its own timeout consequence ("When the trade server
    // does not answer in time: ..."), which is authoritative when it names an unknown outcome.
    bool? documentedUnknown = null;
    bool documentedNotStarted = false;
    if (op.TryGetProperty("description", out var opDescription) && opDescription.ValueKind == JsonValueKind.String)
    {
        var text = opDescription.GetString() ?? "";
        var at = text.IndexOf("does not answer in time", StringComparison.OrdinalIgnoreCase);
        if (at >= 0)
        {
            var tail = text[at..];
            documentedNotStarted = tail.Contains("not-started", StringComparison.OrdinalIgnoreCase);
            if (tail.Contains("X-Request-Outcome: unknown", StringComparison.OrdinalIgnoreCase) ||
                tail.Contains("may still be completed", StringComparison.OrdinalIgnoreCase) ||
                tail.Contains("may still be applied", StringComparison.OrdinalIgnoreCase))
                documentedUnknown = true;
            else if (tail.Contains("nothing was changed", StringComparison.OrdinalIgnoreCase))
                documentedUnknown = false;
        }
    }
    return (min, max, def, kind, documentedUnknown, documentedNotStarted);
}

// 64-bit integers (int64, and uint64 for logins, tickets and other platform ids) stay [long] so the public
// parameter types do not change; a uint64 value above Int64.MaxValue is not a login or ticket id.
static bool IsWideInteger(string? format) => format is "int64" or "uint64";

// Maps an OpenAPI query-parameter schema to a PowerShell type annotation (incl. brackets) and
// whether it should be a [switch] rather than a bound value. Anything without a recognizable
// "type" (plain string, date-time strings, $ref/allOf enums, or a missing schema) falls back to
// [string] -- the wire value is always sent as text regardless of the PowerShell-side type.
static (string TypeAnnotation, bool IsSwitch) MapQueryParamType(JsonElement schema)
{
    if (schema.ValueKind != JsonValueKind.Object) return ("[string]", false);
    string? type = schema.TryGetProperty("type", out var t) ? t.GetString() : null;
    string? format = schema.TryGetProperty("format", out var f) ? f.GetString() : null;

    if (type == "array")
    {
        string elem = "string";
        if (schema.TryGetProperty("items", out var items) && items.ValueKind == JsonValueKind.Object)
        {
            string? itemType = items.TryGetProperty("type", out var it) ? it.GetString() : null;
            string? itemFormat = items.TryGetProperty("format", out var itf) ? itf.GetString() : null;
            if (itemType == "integer") elem = IsWideInteger(itemFormat) ? "long" : "int";
        }
        return ($"[{elem}[]]", false);
    }

    return type switch
    {
        "integer" => (IsWideInteger(format) ? "[long]" : "[int]", false),
        "number" => ("[double]", false),
        "boolean" => ("[switch]", true),
        _ => ("[string]", false),
    };
}
