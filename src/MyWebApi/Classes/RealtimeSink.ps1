# SignalR callbacks run on arbitrary threads without a PowerShell runspace. This compiled
# layer owns everything that must keep working there: it queues immutable payloads, reconnects
# with a fresh token, replays the remembered subscriptions and re-opens the server streams.
# Receive-* remains the single PowerShell consumer.
if (-not ('MyWebApi.RealtimeSink' -as [type])) {
    $libDir = Join-Path $PSScriptRoot '..' 'lib'
    $signalRRefs = @(Get-ChildItem -Path $libDir -Filter '*.dll' -ErrorAction SilentlyContinue | ForEach-Object FullName)
    $required = @('Microsoft.AspNetCore.SignalR.Client.Core.dll', 'Microsoft.AspNetCore.SignalR.Client.dll')
    $signalRRefsPresent = $true
    foreach ($name in $required) {
        if (-not (Test-Path (Join-Path $libDir $name))) { $signalRRefsPresent = $false; break }
    }

    if ($signalRRefsPresent) {
        $frameworkRefs = @(
            'System.Collections', 'System.Collections.Concurrent', 'System.Linq', 'System.Text.Json', 'System.Threading',
            'System.Threading.Tasks', 'System.Runtime', 'System.Runtime.InteropServices', 'System.Memory',
            'System.ComponentModel', 'System.Private.CoreLib', 'netstandard',
            ([psobject].Assembly.Location)
        )
        try {
            Add-Type -CompilerOptions '-nowarn:1701,1702' -ReferencedAssemblies ($frameworkRefs + $signalRRefs) -TypeDefinition (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'RealtimeSink.cs'))
        } catch {
            throw "MyWebApi real-time assemblies are incompatible with this PowerShell/.NET runtime: $($_.Exception.Message)"
        }
    }
}
