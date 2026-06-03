<#
    run-dax.ps1 — run a DAX query against the LIVE Power BI Desktop model.

    When a .pbix is open, Power BI Desktop hosts a local Analysis Services
    engine (msmdsrv.exe) on a random port. This script connects over ADOMD.NET
    and executes a DAX query, printing the result as tab-separated text — handy
    for validating measures from the terminal without touching the report UI.

    Usage:
        .\run-dax.ps1 -Query 'EVALUATE ROW("x", [Returns API (net, ex-VAT)])'

    The port changes whenever Desktop restarts / "Apply" runs. Re-export the
    connection string (DAX Studio) or read msmdsrv.port.txt from the workspace
    temp folder, and update connstr.txt (kept out of source control).
#>
param(
    [Parameter(Mandatory = $true)][string]$Query,
    [string]$Label = ""
)

# ADOMD.NET client library — adjust the path to your install if needed.
$adomd = 'C:\Program Files\Microsoft Office\root\vfs\ProgramFilesX64\Microsoft.NET\ADOMD.NET\130\Microsoft.AnalysisServices.AdomdClient.dll'
Add-Type -Path $adomd | Out-Null

# Connection string: "Data Source=localhost:<port>;Catalog=<db-guid>"
$cs = (Get-Content -Path (Join-Path $PSScriptRoot 'connstr.txt') -Raw).Trim()
$conn = New-Object Microsoft.AnalysisServices.AdomdClient.AdomdConnection($cs)
$conn.Open()
try {
    $cmd = $conn.CreateCommand()
    $cmd.CommandTimeout = 120
    $cmd.CommandText = $Query
    if ($Label) { Write-Output "=== $Label ===" }

    $r = $cmd.ExecuteReader()
    $cols = @(for ($i = 0; $i -lt $r.FieldCount; $i++) { $r.GetName($i) })
    Write-Output ($cols -join "`t")
    Write-Output ("-" * 80)

    $count = 0
    while ($r.Read()) {
        $row = @(for ($i = 0; $i -lt $r.FieldCount; $i++) {
            $v = $r.GetValue($i)
            if ($null -eq $v -or [DBNull]::Value.Equals($v)) { "(null)" } else { $v.ToString() }
        })
        Write-Output ($row -join "`t")
        $count++
    }
    Write-Output ("-" * 80)
    Write-Output "Rows: $count"
    $r.Close()
}
catch { Write-Output "ERROR: $($_.Exception.Message)" }
finally { $conn.Close() }
