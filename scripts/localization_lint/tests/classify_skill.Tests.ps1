BeforeAll {
    $bridgePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'classify_skill.ps1'
    $script:BridgePath = $bridgePath
    . $bridgePath
    $script:PythonRepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../../..'))
    $script:PwshPath = (Get-Process -Id $PID).Path
    $script:Base = '1111111111111111111111111111111111111111'
    $script:Head = '3333333333333333333333333333333333333333'
    $script:Request = [pscustomobject]@{
        path = 'Warhammer 40,000 DARKTIDE/mods/Example Mod/Example_localization.lua'
        modRelativePath = 'Warhammer 40,000 DARKTIDE/mods/Example Mod'
        key = 'return["requested"]'
    }
    $script:SkillResult = [pscustomobject]@{
        result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2'
        counts = [pscustomobject]@{ blocked = 0 }
    }
    $script:Workset = [pscustomobject]@{ status = 'ready' }

    function Invoke-ClassificationTestGit {
        param([Parameter(Mandatory)][string] $Repository,
            [Parameter(Mandatory)][string[]] $Arguments)
        $output = & git -C $Repository @Arguments 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw ("git {0} failed: {1}" -f ($Arguments -join ' '), ($output -join "`n"))
        }
        (($output | Out-String).Trim())
    }
}

Describe 'Skill localization lint classification bridge' {
    It 'deserializes mapped key arrays with zero, one, and multiple values' {
        $cases = @(
            [pscustomobject]@{ Json = '[]'; Count = 0 },
            [pscustomobject]@{ Json = '["return[\"one\"]"]'; Count = 1 },
            [pscustomobject]@{ Json = '["return[\"one\"]","return[\"two\"]"]'; Count = 2 }
        )
        foreach ($case in $cases) {
            $mappedKeys = ConvertFrom-LocalizationMappedKeys -Json $case.Json
            ($mappedKeys -is [array]) | Should -BeTrue
            $mappedKeys.Count | Should -Be $case.Count
        }
    }

    It 'accepts the pinned Skill result shape without blockers when counts.blocked is zero' {
        $skillResult = [ordered]@{
            result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2'
            counts = [ordered]@{ blocked = 0 }; outcome = 'ready'
        }
        $result = New-LocalizationSkillClassification -Requests @($script:Request) `
            -Units @([pscustomobject]@{ key = 'requested'; changeType = 'localized_source'; action = 'NONE' }) `
            -MappedKeys @('return["requested"]') -SkillResult $skillResult `
            -Workset ([ordered]@{ status = 'ready' }) -PrBaseOid $script:Base `
            -BaseOid $script:Base -HeadOid $script:Head

        $result.Succeeded | Should -BeTrue
        $result.Classifications[0].changeType | Should -Be 'localized_source'
        $result.Classifications[0].action | Should -Be 'NONE'
    }

    It 'fails closed when blocked counts, blockers, or required counts evidence are invalid' {
        $units = @([pscustomobject]@{ key = 'requested'; changeType = 'localized_source'; action = 'NONE' })
        $invalidResults = @(
            [pscustomobject]@{
                result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2'
                counts = [pscustomobject]@{ blocked = 1 }
            },
            [pscustomobject]@{
                result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2'
                counts = [pscustomobject]@{ blocked = 0 }; blockers = @('blocked')
            },
            [pscustomobject]@{ result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2' }
        )
        foreach ($skillResult in $invalidResults) {
            $result = New-LocalizationSkillClassification -Requests @($script:Request) -Units $units `
                -MappedKeys @('return["requested"]') -SkillResult $skillResult -Workset $script:Workset `
                -PrBaseOid $script:Base -BaseOid $script:Base -HeadOid $script:Head
            $result.Succeeded | Should -BeFalse
            $result.Classifications[0].status | Should -Be 'blocked'
        }
    }

    It 'requires a ready outcome when the result includes an outcome field' {
        $skillResult = [ordered]@{
            result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2'
            counts = [ordered]@{ blocked = 0 }; outcome = 'technical-block'
        }
        $result = New-LocalizationSkillClassification -Requests @($script:Request) `
            -Units @([pscustomobject]@{ key = 'requested'; changeType = 'localized_source'; action = 'NONE' }) `
            -MappedKeys @('return["requested"]') -SkillResult $skillResult `
            -Workset ([ordered]@{ status = 'ready' }) -PrBaseOid $script:Base `
            -BaseOid $script:Base -HeadOid $script:Head

        $result.Succeeded | Should -BeFalse
    }

    It 'runs the bridge end to end with a fake pinned Skill and keeps only localized_source NONE releasable' {
        $repository = Join-Path $TestDrive 'bridge-repository'
        $skillRoot = Join-Path $TestDrive 'fake-skill'
        $modPath = 'Warhammer 40,000 DARKTIDE/mods/Example Mod'
        $localizationPath = "$modPath/Example_localization.lua"
        $requestPath = Join-Path $TestDrive 'requests.json'
        $fakeSkillScript = Join-Path $skillRoot 'skills/auto-update-darktide-mod/scripts/New-LocalizationWorkset.ps1'
        $luaJitPath = Join-Path $TestDrive 'luajit.exe'
        $luaJitReceiptPath = Join-Path $TestDrive 'luajit-install-receipt.json'
        $previousPythonPath = $env:PYTHONPATH

        $null = New-Item -ItemType Directory -Path $repository -Force
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('init', '-q')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('config', 'user.name', 'Pester Test')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('config', 'user.email', 'pester@example.invalid')
        $localizationFile = Join-Path $repository ($localizationPath.Replace('/', [IO.Path]::DirectorySeparatorChar))
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $localizationFile) -Force
        [IO.File]::WriteAllText($localizationFile, 'return { requested = "Source", other = "Other" }', [Text.UTF8Encoding]::new($false))
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('add', '--all')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('commit', '-q', '-m', 'base')
        $baseOid = Invoke-ClassificationTestGit -Repository $repository -Arguments @('rev-parse', 'HEAD')
        [IO.File]::AppendAllText($localizationFile, "`n-- head`n", [Text.UTF8Encoding]::new($false))
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('add', '--all')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('commit', '-q', '-m', 'head')
        $headOid = Invoke-ClassificationTestGit -Repository $repository -Arguments @('rev-parse', 'HEAD')

        $requestDocument = [ordered]@{
            schemaVersion = 1
            requests = @(
                [ordered]@{ path = $localizationPath; modRelativePath = $modPath; key = 'return["requested"]' },
                [ordered]@{ path = $localizationPath; modRelativePath = $modPath; key = 'return["other"]' }
            )
        }
        [IO.File]::WriteAllText($requestPath, ($requestDocument | ConvertTo-Json -Depth 10 -Compress), [Text.UTF8Encoding]::new($false))

        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $fakeSkillScript) -Force
        $null = Invoke-ClassificationTestGit -Repository $skillRoot -Arguments @('init', '-q')
        $skillBranch = Invoke-ClassificationTestGit -Repository $skillRoot -Arguments @('symbolic-ref', '--short', 'HEAD')
        $skillHeadReference = Join-Path $skillRoot ('.git/refs/heads/' + $skillBranch)
        $skillCommit = & (Get-Command python).Source (Join-Path $script:PythonRepoRoot 'scripts/skill_pin.py') --sha
        if ($LASTEXITCODE -ne 0) { throw 'Could not read the validated Skill pin.' }
        Set-Content -LiteralPath $skillHeadReference -Value $skillCommit -NoNewline
        $fakeSkillContent = @'
[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $BaseOid,
    [string] $ModRelativePath,
    [string] $StagingModPath,
    [string] $OutputPath,
    [string] $LuaJitPath,
    [string] $LuaJitReceiptPath,
    [switch] $PassThru
)
$workset = [ordered]@{
    status = 'ready'
    units = @(
        [ordered]@{ key = 'requested'; containerPath = '$'; changeType = 'localized_source'; action = 'NONE' },
        [ordered]@{ key = 'other'; containerPath = '$'; changeType = 'missing_zh_tw'; action = 'AI_REQUIRED' }
    )
}
$null = New-Item -ItemType Directory -Path (Split-Path -Parent $OutputPath) -Force
[IO.File]::WriteAllText($OutputPath, ($workset | ConvertTo-Json -Depth 10), [Text.UTF8Encoding]::new($false))
[ordered]@{
    result = 'passed'; status = 'ready'; coverageAssurance = 'document-proof-v2'
    counts = [ordered]@{ blocked = 0 }
}
'@
        Set-Content -LiteralPath $fakeSkillScript -Value $fakeSkillContent -Encoding utf8

        Set-Content -LiteralPath $luaJitPath -Value 'fake' -Encoding ascii
        Set-Content -LiteralPath $luaJitReceiptPath -Value '{}' -Encoding ascii
        $pathSeparator = [IO.Path]::PathSeparator
        $env:PYTHONPATH = if ([string]::IsNullOrEmpty($previousPythonPath)) {
            $script:PythonRepoRoot
        } else {
            $script:PythonRepoRoot + $pathSeparator + $previousPythonPath
        }

        Push-Location $repository
        try {
            $output = & $script:PwshPath -NoProfile -File $script:BridgePath `
                -RequestPath $requestPath -PrBase $baseOid -PrHead $headOid -SkillRoot $skillRoot `
                -LuaJitPath $luaJitPath -LuaJitReceiptPath $luaJitReceiptPath -PythonPath (Get-Command python).Source
            $exitCode = $LASTEXITCODE
        }
        finally {
            Pop-Location
            $env:PYTHONPATH = $previousPythonPath
        }

        $exitCode | Should -Be 0
        $classificationJson = ConvertFrom-Json -InputObject ($output -join "`n")
        $classificationJson.classifications.Count | Should -Be 2
        $requested = @($classificationJson.classifications | Where-Object { $_.key -ceq 'return["requested"]' })
        $requested.Count | Should -Be 1
        $requested[0].status | Should -Be 'ready'
        $requested[0].changeType | Should -Be 'localized_source'
        $requested[0].action | Should -Be 'NONE'
        $other = @($classificationJson.classifications | Where-Object { $_.key -ceq 'return["other"]' })
        $other.Count | Should -Be 1
        $other[0].changeType | Should -Be 'missing_zh_tw'
        $other[0].action | Should -Be 'AI_REQUIRED'
        @($classificationJson.classifications | Where-Object {
            $_.changeType -ceq 'localized_source' -and $_.action -ceq 'NONE'
        }).Count | Should -Be 1
    }

    It 'reports the real Skill failure message on stderr and blocks every request of that MOD' {
        $repository = Join-Path $TestDrive 'error-repository'
        $skillRoot = Join-Path $TestDrive 'error-skill'
        $modPath = 'Warhammer 40,000 DARKTIDE/mods/Example Mod'
        $localizationPath = "$modPath/Example_localization.lua"
        $requestPath = Join-Path $TestDrive 'error-requests.json'
        $stderrPath = Join-Path $TestDrive 'error-stderr.txt'
        $fakeSkillScript = Join-Path $skillRoot 'skills/auto-update-darktide-mod/scripts/New-LocalizationWorkset.ps1'
        $luaJitPath = Join-Path $TestDrive 'error-luajit.exe'
        $luaJitReceiptPath = Join-Path $TestDrive 'error-luajit-install-receipt.json'
        $previousPythonPath = $env:PYTHONPATH

        $null = New-Item -ItemType Directory -Path $repository -Force
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('init', '-q')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('config', 'user.name', 'Pester Test')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('config', 'user.email', 'pester@example.invalid')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('commit', '-q', '--allow-empty', '-m', 'base')
        $baseOid = Invoke-ClassificationTestGit -Repository $repository -Arguments @('rev-parse', 'HEAD')
        $localizationFile = Join-Path $repository ($localizationPath.Replace('/', [IO.Path]::DirectorySeparatorChar))
        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $localizationFile) -Force
        [IO.File]::WriteAllText($localizationFile, 'return { requested = "Source" }', [Text.UTF8Encoding]::new($false))
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('add', '--all')
        $null = Invoke-ClassificationTestGit -Repository $repository -Arguments @('commit', '-q', '-m', 'head')
        $headOid = Invoke-ClassificationTestGit -Repository $repository -Arguments @('rev-parse', 'HEAD')

        $requestDocument = [ordered]@{
            schemaVersion = 1
            requests = @([ordered]@{ path = $localizationPath; modRelativePath = $modPath; key = 'return["requested"]' })
        }
        [IO.File]::WriteAllText($requestPath, ($requestDocument | ConvertTo-Json -Depth 10 -Compress), [Text.UTF8Encoding]::new($false))

        $null = New-Item -ItemType Directory -Path (Split-Path -Parent $fakeSkillScript) -Force
        $null = Invoke-ClassificationTestGit -Repository $skillRoot -Arguments @('init', '-q')
        $skillBranch = Invoke-ClassificationTestGit -Repository $skillRoot -Arguments @('symbolic-ref', '--short', 'HEAD')
        $skillHeadReference = Join-Path $skillRoot ('.git/refs/heads/' + $skillBranch)
        $skillCommit = & (Get-Command python).Source (Join-Path $script:PythonRepoRoot 'scripts/skill_pin.py') --sha
        if ($LASTEXITCODE -ne 0) { throw 'Could not read the validated Skill pin.' }
        Set-Content -LiteralPath $skillHeadReference -Value $skillCommit -NoNewline
        $fakeSkillContent = @'
[CmdletBinding()]
param(
    [string] $RepositoryRoot,
    [string] $BaseOid,
    [string] $ModRelativePath,
    [string] $StagingModPath,
    [string] $OutputPath,
    [string] $LuaJitPath,
    [string] $LuaJitReceiptPath,
    [switch] $PassThru
)
[ordered]@{ result = 'blocked'; status = 'blocked'; reason = 'localization_entry_not_unique'; oldCount = 0 }
'@
        Set-Content -LiteralPath $fakeSkillScript -Value $fakeSkillContent -Encoding utf8
        Set-Content -LiteralPath $luaJitPath -Value 'fake' -Encoding ascii
        Set-Content -LiteralPath $luaJitReceiptPath -Value '{}' -Encoding ascii
        $pathSeparator = [IO.Path]::PathSeparator
        $env:PYTHONPATH = if ([string]::IsNullOrEmpty($previousPythonPath)) {
            $script:PythonRepoRoot
        } else {
            $script:PythonRepoRoot + $pathSeparator + $previousPythonPath
        }

        Push-Location $repository
        try {
            $output = & $script:PwshPath -NoProfile -File $script:BridgePath `
                -RequestPath $requestPath -PrBase $baseOid -PrHead $headOid -SkillRoot $skillRoot `
                -LuaJitPath $luaJitPath -LuaJitReceiptPath $luaJitReceiptPath -PythonPath (Get-Command python).Source 2> $stderrPath
        }
        finally {
            Pop-Location
            $env:PYTHONPATH = $previousPythonPath
        }

        $stderr = Get-Content -LiteralPath $stderrPath -Raw
        $stderr | Should -Not -Match 'Error formatting a string'
        $stderr | Should -Match ([regex]::Escape("Skill classification failed for ${modPath}: New-LocalizationWorkset did not write its workset file."))
        $classificationJson = ConvertFrom-Json -InputObject ($output -join "`n")
        $classificationJson.classifications.Count | Should -Be 1
        $classificationJson.classifications[0].key | Should -Be 'return["requested"]'
        $classificationJson.classifications[0].status | Should -Be 'blocked'
        $classificationJson.classifications[0].action | Should -Be 'BLOCKED'
    }

    It 'fails when the receipt-managed LuaJIT executable is missing' {
        $receipt = Join-Path $TestDrive 'install-receipt.json'
        Set-Content -LiteralPath $receipt -Value '{}' -Encoding utf8
        $missingExecutable = Join-Path $TestDrive 'ai-test-environment/luajit/pinned/luajit'

        { Assert-LuaJitInstallInputs -LuaJitPath $missingExecutable -LuaJitReceiptPath $receipt } |
            Should -Throw '*LuaJIT executable or install receipt is missing.*'
    }

    It 'classifies the requested key when unrelated head keys already contain zh-tw' {
        $units = @(
            [pscustomobject]@{ key = 'requested'; containerPath = '$'; changeType = 'localized_source'; action = 'NONE' },
            [pscustomobject]@{
                key = 'translated'; containerPath = '$'; changeType = 'source_and_translation_changed'; action = 'AI_REQUIRED'
                new = @{ zhTwExpression = @{ raw = '"已有繁中"' } }
            }
        )
        $mapped = @('return["requested"]', 'return["translated"]')
        $result = New-LocalizationSkillClassification -Requests @($script:Request) -Units $units `
            -MappedKeys $mapped -SkillResult $script:SkillResult -Workset $script:Workset `
            -PrBaseOid $script:Base -BaseOid $script:Base -HeadOid $script:Head

        $result.Succeeded | Should -BeTrue
        $result.Classifications.Count | Should -Be 1
        $result.Classifications[0].key | Should -Be $script:Request.key
        $result.Classifications[0].changeType | Should -Be 'localized_source'
        $result.Classifications[0].action | Should -Be 'NONE'
    }

    It 'does not reclassify an OLD zh-tw key as localized_source NONE' {
        $unit = [pscustomobject]@{
            key = 'requested'; containerPath = '$'; changeType = 'source_and_translation_changed'; action = 'AI_REQUIRED'
            old = @{ zhTwExpression = @{ raw = '"舊繁中"' } }
            new = @{ zhTwExpression = $null }
        }
        $result = New-LocalizationSkillClassification -Requests @($script:Request) -Units @($unit) `
            -MappedKeys @('return["requested"]') -SkillResult $script:SkillResult -Workset $script:Workset `
            -PrBaseOid $script:Base -BaseOid $script:Base -HeadOid $script:Head

        $result.Succeeded | Should -BeTrue
        $result.Classifications[0].changeType | Should -Be 'source_and_translation_changed'
        $result.Classifications[0].action | Should -Be 'AI_REQUIRED'
    }

    It 'blocks every request in a MOD when a lint key maps to multiple Skill units' {
        $units = @(
            [pscustomobject]@{ key = 'requested'; containerPath = '$'; changeType = 'localized_source'; action = 'NONE' },
            [pscustomobject]@{ key = 'requested'; containerPath = '$'; changeType = 'localized_source'; action = 'NONE' }
        )
        $result = New-LocalizationSkillClassification -Requests @($script:Request) -Units $units `
            -MappedKeys @('return["requested"]', 'return["requested"]') `
            -SkillResult $script:SkillResult -Workset $script:Workset `
            -PrBaseOid $script:Base -BaseOid $script:Base -HeadOid $script:Head

        $result.Succeeded | Should -BeFalse
        $result.Classifications[0].status | Should -Be 'blocked'
        $result.Classifications[0].action | Should -Be 'BLOCKED'
    }
}
