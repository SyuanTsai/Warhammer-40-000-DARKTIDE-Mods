# TEMPORARY (SYP-743): run selected RuntimeWorkset cases against single-edit
# copies of the Skill checkout. Each mutation must make at least one case fail.
param([Parameter(Mandatory)][string] $SkillRoot, [Parameter(Mandatory)][string] $MutationPath,
    [Parameter(Mandatory)][string] $OutRoot, [Parameter(Mandatory)][string] $PesterManifestPath,
    [Parameter(Mandatory)][string] $LuaJitPath, [Parameter(Mandatory)][string] $LuaJitReceiptPath)
$ErrorActionPreference = 'Stop'
$mutations = Get-Content -LiteralPath $MutationPath -Raw | ConvertFrom-Json
$summary = [Collections.Generic.List[string]]::new()
$allKilled = $true
foreach ($mutation in $mutations) {
    $copy = Join-Path $env:RUNNER_TEMP ('mut-' + [guid]::NewGuid().ToString('N'))
    Copy-Item -LiteralPath $SkillRoot -Destination $copy -Recurse
    $file = Join-Path $copy $mutation.file
    $text = [IO.File]::ReadAllText($file)
    $count = ([regex]::Matches($text, [regex]::Escape($mutation.from))).Count
    if ($count -ne 1) { $summary.Add("$($mutation.name): ANCHOR_COUNT=$count"); $allKilled = $false; continue }
    [IO.File]::WriteAllText($file, $text.Replace($mutation.from, $mutation.to))
    $log = Join-Path $OutRoot ("mutation-" + $mutation.id + '.log')
    pwsh -NoProfile -File (Join-Path $copy 'tests/Invoke-LoadoutPhaseA.ps1') -InputRoot (Join-Path $env:RUNNER_TEMP 'no-original-packages') -Mode RuntimeWorkset `
        -PesterManifestPath $PesterManifestPath -LuaJitPath $LuaJitPath -LuaJitReceiptPath $LuaJitReceiptPath -FullName $mutation.filter *>&1 | Set-Content -LiteralPath $log
    $exit = $LASTEXITCODE
    $failed = @(Get-Content -LiteralPath $log | Where-Object { $_ -match '\[-\]' } | ForEach-Object { ($_ -replace '\x1b\[[0-9;]*m', '').Trim() })
    $killed = $exit -ne 0 -and $failed.Count -gt 0
    if (-not $killed) { $allKilled = $false }
    $summary.Add("$($mutation.name): exit=$exit killed=$killed failed=$($failed.Count)")
    foreach ($line in $failed) { $summary.Add("    $line") }
    Remove-Item -LiteralPath $copy -Recurse -Force
}
$summary | Set-Content -LiteralPath (Join-Path $OutRoot 'mutations-summary.txt')
$summary
if (-not $allKilled) { exit 1 }
