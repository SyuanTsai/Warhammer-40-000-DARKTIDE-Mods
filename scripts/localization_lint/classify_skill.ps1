#requires -Version 7.0
[CmdletBinding()]
param(
    [string] $RequestPath,
    [string] $PrBase,
    [string] $PrHead,
    [string] $SkillRoot,
    [string] $LuaJitPath,
    [string] $LuaJitReceiptPath,
    [string] $PythonPath = 'python3'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:SkillPinReader = Join-Path (Split-Path -Parent $PSScriptRoot) 'skill_pin.py'
$script:ModRoot = 'Warhammer 40,000 DARKTIDE/mods/'

function Invoke-GitText {
    param([Parameter(Mandatory)][string] $WorkingDirectory,
        [Parameter(Mandatory)][string[]] $Arguments)
    $output = & git -C $WorkingDirectory @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    if ($exitCode -ne 0) {
        throw ("git {0} failed with exit code {1}: {2}" -f ($Arguments -join ' '), $exitCode, ($output -join "`n"))
    }
    (($output | Out-String).Trim())
}

function Get-ExpectedModPath {
    param([Parameter(Mandatory)][string] $Path)
    if (-not $Path.StartsWith($script:ModRoot, [StringComparison]::Ordinal) -or
        -not $Path.EndsWith('_localization.lua', [StringComparison]::Ordinal) -or
        $Path.Contains('\')) { return $null }
    $tail = $Path.Substring($script:ModRoot.Length)
    $separator = $tail.IndexOf('/')
    if ($separator -le 0 -or $separator -eq ($tail.Length - 1)) { return $null }
    foreach ($part in $Path.Split('/')) {
        if ([string]::IsNullOrEmpty($part) -or $part -ceq '.' -or $part -ceq '..') { return $null }
    }
    $script:ModRoot + $tail.Substring(0, $separator)
}

function Assert-LuaJitInstallInputs {
    param(
        [Parameter(Mandatory)][string] $LuaJitPath,
        [Parameter(Mandatory)][string] $LuaJitReceiptPath
    )
    if (-not (Test-Path -LiteralPath $LuaJitPath -PathType Leaf) -or
        -not (Test-Path -LiteralPath $LuaJitReceiptPath -PathType Leaf)) {
        throw 'LuaJIT executable or install receipt is missing.'
    }
}

function Get-LocalizationObjectField {
    param(
        [AllowNull()][object] $InputObject,
        [Parameter(Mandatory)][string] $Name,
        [Parameter(Mandatory)][ref] $Value
    )

    $Value.Value = $null
    if ($null -eq $InputObject) { return $false }
    if ($InputObject -is [Collections.IDictionary]) {
        if (-not $InputObject.Contains($Name)) { return $false }
        $Value.Value = $InputObject[$Name]
        return $true
    }
    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) { return $false }
    $Value.Value = $property.Value
    $true
}

function ConvertFrom-LocalizationMappedKeys {
    param([Parameter(Mandatory)][string] $Json)

    $mappedKeys = ConvertFrom-Json -InputObject $Json -NoEnumerate
    if ($mappedKeys -isnot [array]) {
        throw 'Shared Skill-unit key mapping did not return a JSON array.'
    }
    return ,$mappedKeys
}

function New-LocalizationSkillClassification {
    param(
        [Parameter(Mandatory)][object[]] $Requests,
        [Parameter(Mandatory)][object[]] $Units,
        [Parameter(Mandatory)][object[]] $MappedKeys,
        [Parameter(Mandatory)] $SkillResult,
        [Parameter(Mandatory)] $Workset,
        [Parameter(Mandatory)][string] $PrBaseOid,
        [Parameter(Mandatory)][string] $BaseOid,
        [Parameter(Mandatory)][string] $HeadOid
    )

    $resultValue = $null
    $skillStatusValue = $null
    $assuranceValue = $null
    $countsValue = $null
    $blockedCountValue = $null
    $worksetStatusValue = $null
    $blockersValue = $null
    $outcomeValue = $null
    $hasResult = Get-LocalizationObjectField -InputObject $SkillResult -Name 'result' -Value ([ref]$resultValue)
    $hasSkillStatus = Get-LocalizationObjectField -InputObject $SkillResult -Name 'status' -Value ([ref]$skillStatusValue)
    $hasAssurance = Get-LocalizationObjectField -InputObject $SkillResult -Name 'coverageAssurance' -Value ([ref]$assuranceValue)
    $hasCounts = Get-LocalizationObjectField -InputObject $SkillResult -Name 'counts' -Value ([ref]$countsValue)
    $hasBlockedCount = if ($hasCounts) {
        Get-LocalizationObjectField -InputObject $countsValue -Name 'blocked' -Value ([ref]$blockedCountValue)
    } else { $false }
    $hasWorksetStatus = Get-LocalizationObjectField -InputObject $Workset -Name 'status' -Value ([ref]$worksetStatusValue)
    $hasBlockers = Get-LocalizationObjectField -InputObject $SkillResult -Name 'blockers' -Value ([ref]$blockersValue)
    $hasOutcome = Get-LocalizationObjectField -InputObject $SkillResult -Name 'outcome' -Value ([ref]$outcomeValue)

    $blockersCount = 0
    $blockersValid = $true
    if ($hasBlockers -and $null -ne $blockersValue) {
        if ($blockersValue -is [array]) {
            $blockersCount = $blockersValue.Count
        } else {
            $blockersCount = 1
            $blockersValid = $false
        }
    }
    $blockedCountIsInteger = ($blockedCountValue -is [sbyte] -or $blockedCountValue -is [byte] -or
        $blockedCountValue -is [int16] -or $blockedCountValue -is [uint16] -or
        $blockedCountValue -is [int32] -or $blockedCountValue -is [uint32] -or
        $blockedCountValue -is [int64] -or $blockedCountValue -is [uint64])
    $blockedCountIsZero = ($hasBlockedCount -and $blockedCountIsInteger -and $blockedCountValue -eq 0)
    $outcomeIsReady = (-not $hasOutcome -or ($outcomeValue -is [string] -and $outcomeValue -ceq 'ready'))
    $assurance = if ($hasAssurance) { [string]$assuranceValue } else { '' }
    $ready = ($hasResult -and [string]$resultValue -ceq 'passed' -and
        $hasSkillStatus -and [string]$skillStatusValue -ceq 'ready' -and
        $hasWorksetStatus -and [string]$worksetStatusValue -ceq 'ready' -and
        $blockedCountIsZero -and $blockersValid -and $blockersCount -eq 0 -and
        $outcomeIsReady -and $assurance -ceq 'document-proof-v2')
    $matches = [Collections.Generic.List[int]]::new()
    $selected = [Collections.Generic.HashSet[int]]::new()

    if ($MappedKeys.Count -ne $Units.Count) { $ready = $false }
    foreach ($request in $Requests) {
        $found = [Collections.Generic.List[int]]::new()
        for ($index = 0; $index -lt [Math]::Min($MappedKeys.Count, $Units.Count); $index++) {
            if ([string]::Equals([string]$MappedKeys[$index], [string]$request.key, [StringComparison]::Ordinal)) {
                $found.Add($index)
            }
        }
        if ($found.Count -ne 1 -or ($found.Count -eq 1 -and -not $selected.Add($found[0]))) {
            $ready = $false
            $matches.Add(-1)
        }
        else {
            $matches.Add($found[0])
        }
    }

    $records = [Collections.Generic.List[object]]::new()
    for ($index = 0; $index -lt $Requests.Count; $index++) {
        $request = $Requests[$index]
        $unitIndex = $matches[$index]
        $unit = if ($unitIndex -ge 0) { $Units[$unitIndex] } else { $null }
        $changeType = if ($ready -and $null -ne $unit) { [string]$unit.changeType } else { 'blocked' }
        $action = if ($ready -and $null -ne $unit) { [string]$unit.action } else { 'BLOCKED' }
        if ([string]::IsNullOrWhiteSpace($changeType) -or [string]::IsNullOrWhiteSpace($action)) {
            $ready = $false
            $changeType = 'blocked'
            $action = 'BLOCKED'
        }
        $records.Add([ordered]@{
            path = [string]$request.path
            modRelativePath = [string]$request.modRelativePath
            key = [string]$request.key
            changeType = $changeType
            action = $action
            status = if ($ready) { 'ready' } else { 'blocked' }
            blockersCount = if ($ready) { 0 } else { [Math]::Max(1, $blockersCount) }
            coverageAssurance = $assurance
            prBaseOid = $PrBaseOid
            baseOid = $BaseOid
            headOid = $HeadOid
        })
    }

    # A bad unit encountered late invalidates every key from this MOD.
    if (-not $ready) {
        foreach ($record in $records) {
            $record.changeType = 'blocked'
            $record.action = 'BLOCKED'
            $record.status = 'blocked'
            $record.blockersCount = [Math]::Max(1, $blockersCount)
        }
    }
    [pscustomobject]@{ Succeeded = $ready; Classifications = @($records) }
}

function Invoke-LocalizationSkillClassification {
    param(
        [Parameter(Mandatory)][string] $RequestFile,
        [Parameter(Mandatory)][string] $Base,
        [Parameter(Mandatory)][string] $Head,
        [Parameter(Mandatory)][string] $PinnedSkillRoot,
        [Parameter(Mandatory)][string] $PinnedLuaJitPath,
        [Parameter(Mandatory)][string] $PinnedLuaJitReceiptPath,
        [Parameter(Mandatory)][string] $PythonExecutable
    )

    foreach ($value in @($Base, $Head)) {
        if ($value -notmatch '^[0-9a-f]{40}$') { throw 'PR base/head must be full commit OIDs.' }
    }
    $pinOutput = @(& $PythonExecutable $script:SkillPinReader '--sha' 2>&1)
    if ($LASTEXITCODE -ne 0 -or $pinOutput.Count -ne 1 -or $pinOutput[0] -cnotmatch '\A[0-9a-f]{40}\z') {
        throw 'Unable to read the validated Skill pin.'
    }
    $skillCommit = [string]$pinOutput[0]
    $repoRoot = Invoke-GitText -WorkingDirectory (Get-Location).Path -Arguments @('rev-parse', '--show-toplevel')
    $skillRootFull = [IO.Path]::GetFullPath($PinnedSkillRoot)
    if (-not (Test-Path -LiteralPath $skillRootFull -PathType Container)) { throw 'Skill root does not exist.' }
    $actualSkillCommit = Invoke-GitText -WorkingDirectory $skillRootFull -Arguments @('rev-parse', 'HEAD')
    if (-not [string]::Equals($actualSkillCommit, $skillCommit, [StringComparison]::Ordinal)) {
        throw 'Skill checkout does not match the pinned commit.'
    }
    Assert-LuaJitInstallInputs -LuaJitPath $PinnedLuaJitPath -LuaJitReceiptPath $PinnedLuaJitReceiptPath
    $baseOid = Invoke-GitText -WorkingDirectory $repoRoot -Arguments @('merge-base', $Base, $Head)
    if ($baseOid -notmatch '^[0-9a-f]{40}$') { throw 'git merge-base did not return a full commit OID.' }

    $requestDocument = Get-Content -LiteralPath $RequestFile -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
    if ($requestDocument.schemaVersion -ne 1 -or $requestDocument.requests -isnot [array]) {
        throw 'Skill request file has an unsupported schema.'
    }
    $requests = @($requestDocument.requests)
    if ($requests.Count -eq 0) { throw 'Skill request file has no missing-translation keys.' }
    $requestGroups = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::Ordinal)
    $seenRequests = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($request in $requests) {
        if ($null -eq $request -or -not ($request -is [Collections.IDictionary])) {
            throw 'Skill request entry has an invalid shape.'
        }
        $expectedMod = Get-ExpectedModPath -Path ([string]$request.path)
        if ($null -eq $expectedMod -or -not [string]::Equals($expectedMod, [string]$request.modRelativePath,
                [StringComparison]::Ordinal) -or [string]::IsNullOrEmpty([string]$request.key)) {
            throw 'Skill request path, MOD path, or lint key is invalid.'
        }
        $identity = [string]$request.path + [char]0 + [string]$request.key
        if (-not $seenRequests.Add($identity)) { throw 'Skill request list contains a duplicate path/key.' }
        if (-not $requestGroups.ContainsKey($expectedMod)) {
            $requestGroups[$expectedMod] = [Collections.Generic.List[object]]::new()
        }
        $requestGroups[$expectedMod].Add($request)
    }

    $classifications = [Collections.Generic.List[object]]::new()
    $skillScript = Join-Path $skillRootFull 'skills/auto-update-darktide-mod/scripts/New-LocalizationWorkset.ps1'
    if (-not (Test-Path -LiteralPath $skillScript -PathType Leaf)) { throw 'Pinned New-LocalizationWorkset.ps1 is missing.' }
    foreach ($modPath in $requestGroups.Keys) {
        $temporaryRoot = Join-Path $repoRoot ('.localization-skill-temp/' + [guid]::NewGuid().ToString('N'))
        $temporaryFull = [IO.Path]::GetFullPath($temporaryRoot)
        $repoPrefix = [IO.Path]::GetFullPath($repoRoot).TrimEnd([IO.Path]::DirectorySeparatorChar) + [IO.Path]::DirectorySeparatorChar
        if (-not $temporaryFull.StartsWith($repoPrefix, [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Temporary classification path escaped the repository.'
        }
        $modRequests = [object[]]$requestGroups[$modPath].ToArray()
        try {
            $null = New-Item -ItemType Directory -Path $temporaryFull -Force
            $archivePath = Join-Path $temporaryFull 'head.tar'
            $extractRoot = Join-Path $temporaryFull 'staging'
            $null = New-Item -ItemType Directory -Path $extractRoot -Force
            $null = & git -C $repoRoot archive --format=tar ("--output={0}" -f $archivePath) $Head -- $modPath 2>&1
            if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $archivePath -PathType Leaf)) {
                throw 'git archive failed for the PR head MOD tree.'
            }
            $null = & tar -xf $archivePath -C $extractRoot 2>&1
            if ($LASTEXITCODE -ne 0) { throw 'Unable to extract the PR head MOD archive.' }
            $stagingModPath = Join-Path $extractRoot $modPath
            if (-not (Test-Path -LiteralPath $stagingModPath -PathType Container)) {
                throw 'PR head archive did not contain the requested MOD path.'
            }
            $worksetPath = Join-Path (Join-Path $temporaryFull 'review-artifacts') 'localization-workset.json'
            $global:LASTEXITCODE = 0
            $skillOutput = @(& $skillScript -RepositoryRoot $repoRoot -BaseOid $baseOid `
                -ModRelativePath $modPath -StagingModPath $stagingModPath -OutputPath $worksetPath `
                -LuaJitPath ([IO.Path]::GetFullPath($PinnedLuaJitPath)) `
                -LuaJitReceiptPath ([IO.Path]::GetFullPath($PinnedLuaJitReceiptPath)) -PassThru)
            $skillExitCode = $LASTEXITCODE
            if ($skillExitCode -ne 0) { throw "New-LocalizationWorkset exited with code $skillExitCode." }
            if ($skillOutput.Count -ne 1) { throw 'New-LocalizationWorkset returned an unexpected output shape.' }
            $skillResult = $skillOutput[0]
            if (-not (Test-Path -LiteralPath $worksetPath -PathType Leaf)) {
                throw 'New-LocalizationWorkset did not write its workset file.'
            }
            $workset = Get-Content -LiteralPath $worksetPath -Raw -Encoding utf8 | ConvertFrom-Json -AsHashtable
            $units = @($workset.units)
            $unitProjection = @($units | ForEach-Object {
                [ordered]@{ containerPath = $_.containerPath; key = $_.key }
            })
            $unitJson = ConvertTo-Json -InputObject ([object[]]$unitProjection) -Depth 5 -Compress
            $mappedOutput = $unitJson | & $PythonExecutable -m scripts.localization_lint.workset_keys 2>&1
            if ($LASTEXITCODE -ne 0) { throw 'Shared Skill-unit key mapping failed.' }
            $mappedKeys = ConvertFrom-LocalizationMappedKeys -Json ($mappedOutput -join "`n")
            $classification = New-LocalizationSkillClassification -Requests $modRequests -Units $units `
                -MappedKeys $mappedKeys -SkillResult $skillResult -Workset $workset `
                -PrBaseOid $Base -BaseOid $baseOid -HeadOid $Head
            foreach ($record in $classification.Classifications) { $classifications.Add($record) }
        }
        catch {
            [Console]::Error.WriteLine(("Skill classification failed for {0}: {1}" -f $modPath, $_.Exception.Message))
            foreach ($request in $modRequests) {
                $classifications.Add([ordered]@{
                    path = [string]$request.path; modRelativePath = [string]$request.modRelativePath
                    key = [string]$request.key; changeType = 'blocked'; action = 'BLOCKED'
                    status = 'blocked'; blockersCount = 1; coverageAssurance = 'unknown'
                    prBaseOid = $Base; baseOid = $baseOid; headOid = $Head
                })
            }
        }
        finally {
            if (Test-Path -LiteralPath $temporaryFull) {
                Remove-Item -LiteralPath $temporaryFull -Recurse -Force
            }
        }
    }

    [ordered]@{
        schemaVersion = 1; skillOid = $skillCommit
        prBaseOid = $Base; baseOid = $baseOid; headOid = $Head
        classifications = $classifications.ToArray()
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    try {
        foreach ($parameterValue in @($RequestPath, $PrBase, $PrHead, $SkillRoot, $LuaJitPath, $LuaJitReceiptPath)) {
            if ([string]::IsNullOrWhiteSpace($parameterValue)) { throw 'All request, PR, Skill, and LuaJIT parameters are required.' }
        }
        $result = Invoke-LocalizationSkillClassification -RequestFile $RequestPath -Base $PrBase -Head $PrHead `
            -PinnedSkillRoot $SkillRoot -PinnedLuaJitPath $LuaJitPath `
            -PinnedLuaJitReceiptPath $LuaJitReceiptPath -PythonExecutable $PythonPath
        $json = ConvertTo-Json -InputObject $result -Depth 20 -Compress
        [Console]::Out.WriteLine($json)
        if (@($result.classifications | Where-Object { $_.status -cne 'ready' -or $_.blockersCount -ne 0 }).Count) { exit 1 }
    }
    catch {
        [Console]::Error.WriteLine($_.Exception.Message)
        exit 1
    }
}
