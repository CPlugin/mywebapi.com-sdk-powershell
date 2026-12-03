# * The session context is a single module-scoped hashtable. Kept as a hashtable
#   (not a class) so InModuleScope tests can inspect it without type coupling.
$script:MyWebApiContext = $null

# ! The session holds the bearer token in AccessToken. Printing a session (`$session`, or a realtime
# !   connection, which carries it) must not show it, so the default view lists only harmless
# !   properties and the session's string form, used when it is nested in another object, names the
# !   host alone. `Format-List *` still shows every property: that is an explicit request.
Update-TypeData -TypeName 'MyWebApi.Session' -Force `
    -DefaultDisplayPropertySet BaseUrl, Authority, ClientId, Scope, DefaultTradePlatform, ExpiresAt
Update-TypeData -TypeName 'MyWebApi.Session' -Force -MemberType ScriptMethod -MemberName ToString `
    -Value { "MyWebApi session ($($this.BaseUrl))" }
