<#
.SYNOPSIS
Copies WVU-GOLD GameMonkey scripts into Omni-bot and starts a local map in the Omni-bot waypoint mod.
.DESCRIPTION
A normal launch stages scripts for the session and removes the temporary copy when ET: Legacy exits.
OPTION | DESCRIPTION | PARAMETERS
-InstallPath: Set the ET: Legacy installation folder. | <path>
-RepoPath: Set the WVU-GOLD checkout folder. | <path>
-Map: Choose the map to load. | <map name> (default: oasis)
-GameHome: Set the launcher's game profile folder. | <path>
-MatchMode: Use the normal countdown, hold warmup, or start immediately. | Standard (default), Warmup, Immediate
-AllowMultiple: Allow another ET: Legacy client to open. | None
-ListScripts: List the repository's .gm files. | None
-DeployOnly: Stage a persistent copy of the scripts and exit. | None
-SkipDeploy: Launch using a previously staged copy. | None
-WhatIf: Preview the actions the launcher would take. | None
-Confirm: Prompt before actions that change files or launch the game. | None
#>
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'DeployAndLaunch')]
param(
    [string]$InstallPath = 'C:\Program Files\ETLegacy',

    [string]$RepoPath = (Split-Path -Parent $PSScriptRoot),

    [ValidatePattern('^[A-Za-z0-9_-]+\z')]
    [string]$Map = 'oasis',

    [string]$GameHome = (Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WVU-GOLD\ETLegacy'),

    [ValidateSet('Standard', 'Warmup', 'Immediate')]
    [string]$MatchMode = 'Standard',

    [switch]$AllowMultiple,

    [Parameter(Mandatory, ParameterSetName = 'List')]
    [switch]$ListScripts,

    [Parameter(Mandatory, ParameterSetName = 'DeployOnly')]
    [switch]$DeployOnly,

    [Parameter(Mandatory, ParameterSetName = 'LaunchOnly')]
    [switch]$SkipDeploy
)

$ErrorActionPreference = 'Stop'
$repoScripts = Join-Path $RepoPath 'scripts'
$scripts = @()
if (!$SkipDeploy) {
    if (!(Test-Path -LiteralPath $repoScripts -PathType Container)) {
        throw "Repository scripts folder not found at $repoScripts. Pass the checkout folder with -RepoPath or save this launcher in the repo's tools folder."
    }
    $scriptRoot = (Resolve-Path -LiteralPath $repoScripts).ProviderPath
    $scripts = @(Get-ChildItem -LiteralPath $scriptRoot -File -Recurse -Filter '*.gm' | Sort-Object FullName)
}
if ($ListScripts) {
    if ($scripts.Count -eq 0) {
        Write-Host 'The repository has no .gm files.'
    }
    foreach ($script in $scripts) {
        $script.FullName.Substring($scriptRoot.Length + 1).Replace('\', '/')
    }
    return
}

$install = (Resolve-Path -LiteralPath $InstallPath).ProviderPath
$client = Join-Path $install 'etl.exe'
$gameHomePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($GameHome)
$stockBotFolder = Join-Path $install 'legacy\omni-bot'
$botFolder = Join-Path $gameHomePath 'omni-bot'
$temporaryRuntime = !$DeployOnly -and !$SkipDeploy
if ($temporaryRuntime) {
    $botFolder = Join-Path $gameHomePath ('wvu-gold-session-' + [guid]::NewGuid().ToString('N'))
}
$liveScripts = Join-Path $botFolder 'et\scripts'

if (!(Test-Path -LiteralPath $client -PathType Leaf)) {
    throw "ET: Legacy executable not found at $client. Pass the game folder with -InstallPath."
}
if (!(Test-Path -LiteralPath (Join-Path $install 'omnibot\omnibot_et.pk3') -PathType Leaf)) {
    throw "The Omni-bot waypoint mod is missing from $install\omnibot. Install the waypoint mod in the game folder."
}
if (!(Test-Path -LiteralPath (Join-Path $stockBotFolder 'et\scripts') -PathType Container)) {
    throw "Omni-bot scripts folder not found under $stockBotFolder. Check the ET: Legacy installation."
}

if (!$DeployOnly -and !$AllowMultiple -and !$WhatIfPreference) {
    $runningGames = @(Get-Process -Name etl -ErrorAction SilentlyContinue)
    if ($runningGames.Count -gt 0) {
        $processIds = $runningGames.Id -join ', '
        throw "ET: Legacy is already running (PID $processIds). Close it before launching again, or use -AllowMultiple for a second client."
    }
}

$game = $null
try {
    if (!$SkipDeploy) {
        if ($PSCmdlet.ShouldProcess($botFolder, 'Stage the Omni-bot runtime in the WVU-GOLD game profile')) {
            robocopy.exe $stockBotFolder $botFolder /E /XJ /R:1 /W:1 /NFL /NDL /NJH /NJS /NP | Out-Null
            if ($LASTEXITCODE -ge 8) {
                throw "Could not stage the Omni-bot runtime in $botFolder (Robocopy exit code $LASTEXITCODE)."
            }
        }
        foreach ($script in $scripts) {
            $relative = $script.FullName.Substring($scriptRoot.Length + 1)
            $destination = Join-Path $liveScripts $relative
            if ((Test-Path -LiteralPath $destination -PathType Leaf) -and
                (Get-FileHash -LiteralPath $script.FullName).Hash -eq (Get-FileHash -LiteralPath $destination).Hash) {
                continue
            }
            if ($PSCmdlet.ShouldProcess($destination, "Copy $relative from the repository")) {
                try {
                    New-Item -ItemType Directory -Path (Split-Path -Parent $destination) -Force | Out-Null
                    Copy-Item -LiteralPath $script.FullName -Destination $destination -Force
                }
                catch [System.UnauthorizedAccessException] {
                    throw "Windows denied access to $destination. Choose a writable profile folder with -GameHome."
                }
            }
        }
        $catalog = Join-Path $liveScripts 'wvu_gold_scripts.gm'
        if ($PSCmdlet.ShouldProcess($catalog, 'Write the in-game script list')) {
            if ($scripts.FullName -contains (Join-Path $scriptRoot 'wvu_gold_scripts.gm')) {
                throw 'The file wvu_gold_scripts.gm is reserved for the generated script list.'
            }
            $catalogLines = @(
                'Commands["goldscripts"] = {'
                '    Func = function(args) {'
                '        print("[GOLD] Repository bot scripts");'
            )
            foreach ($script in $scripts) {
                $relative = $script.FullName.Substring($scriptRoot.Length + 1).Replace('\', '/')
                $catalogLines += '        print("' + $relative + '");'
            }
            if ($scripts.Count -eq 0) {
                $catalogLines += '        print("No .gm files found.");'
            }
            $catalogLines += @(
                '    },'
                '    Help = "List WVU-GOLD repository bot scripts.",'
                '};'
            )
            [IO.File]::WriteAllLines($catalog, [string[]]$catalogLines)

            $autoexec = Join-Path $liveScripts 'et_autoexec.gm'
            $registerCatalog = 'ExecScript("wvu_gold_scripts.gm");'
            if (!(Select-String -LiteralPath $autoexec -SimpleMatch $registerCatalog -Quiet)) {
                [IO.File]::AppendAllText($autoexec, "`r`n$registerCatalog`r`n")
            }
        }
        if ($scripts.Count -eq 0) {
            Write-Host 'The repository has no .gm files to copy.'
        }
    }

    if ($SkipDeploy -and !(Test-Path -LiteralPath $liveScripts -PathType Container)) {
        throw "No staged Omni-bot scripts found at $liveScripts. Run without -SkipDeploy to set up this profile."
    }

    if ($DeployOnly) {
        return
    }

    $consoleLog = Join-Path $gameHomePath 'omnibot\etconsole.log'
    if ($PSCmdlet.ShouldProcess($client, "Start the Omni-bot waypoint mod on $Map using $gameHomePath")) {
        New-Item -ItemType Directory -Path $gameHomePath -Force | Out-Null
        $arguments = @(
            '+set', 'fs_homepath', ('"' + $gameHomePath + '"'),
            '+set', 'fs_game', 'omnibot',
            '+set', 'dedicated', '0',
            '+set', 'omnibot_enable', '1',
            '+set', 'omnibot_path', ('"' + $botFolder + '"'),
            '+set', 'cg_omnibotdrawing', '1',
            '+set', 'r_fullscreen', '0',
            '+set', 'logfile', '2'
        )
        if ($MatchMode -eq 'Warmup') {
            $arguments += @('+set', 'g_doWarmup', '1', '+set', 'match_minplayers', '99')
        } else {
            # Restore the mod defaults when reusing a profile from Warmup mode.
            $arguments += @('+set', 'g_doWarmup', '0', '+set', 'match_minplayers', '4')
        }
        $arguments += @('+devmap', $Map)
        if ($MatchMode -eq 'Immediate') {
            # The engine ignores a restart issued in the same frame as devmap.
            $arguments += @('+wait', '2', '+map_restart', '0')
        }
        Write-Host "Starting the Omni-bot waypoint mod on $Map ($MatchMode). Game log: $consoleLog"
        $game = Start-Process -FilePath $client -WorkingDirectory $install -ArgumentList $arguments -PassThru
        if ($game.WaitForExit(5000)) {
            throw "ET: Legacy exited during startup (exit code $($game.ExitCode)). Game log, if created: $consoleLog"
        }
        Write-Host "ET: Legacy is running (process $($game.Id))."
    }

    if (!$WhatIfPreference -and (Test-Path -LiteralPath (Join-Path $liveScripts 'wvu_gold_scripts.gm') -PathType Leaf)) {
        Write-Host 'In the game console, run /bot goldscripts to list the repo scripts.'
    }
    if ($null -ne $game) {
        Write-Host 'Quit ET: Legacy to clean up this session.'
        $game.WaitForExit()
    }
}
finally {
    if ($temporaryRuntime -and ($null -eq $game -or $game.HasExited) -and
        (Test-Path -LiteralPath $botFolder -PathType Container)) {
        $runtime = Get-Item -LiteralPath $botFolder
        $resolvedHome = (Resolve-Path -LiteralPath $gameHomePath).ProviderPath
        if ($runtime.Parent.FullName -ne $resolvedHome -or
            $runtime.Name -notmatch '^wvu-gold-session-[0-9a-f]{32}$' -or
            ($runtime.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Refusing to remove an unexpected runtime path: $botFolder"
        }
        Remove-Item -LiteralPath $runtime.FullName -Recurse -Force
        Write-Host 'Removed the temporary Omni-bot runtime.'
    }
}
