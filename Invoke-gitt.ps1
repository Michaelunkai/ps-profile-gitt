$__extractedFunctionName = 'gitt'
$__extractedCommandName = 'gitt'
$__extractedScriptPath = $PSCommandPath
$__extractedArgs = @($args)
if ($__extractedArgs -contains '-SelfTest') {
    [pscustomobject]@{
        Function = $__extractedFunctionName
        Command = $__extractedCommandName
        Script = $__extractedScriptPath
        Exists = [bool](Test-Path -LiteralPath $__extractedScriptPath)
        Mode = 'SelfTest'
    } | ConvertTo-Json -Compress
    return
}

function gitt {
    param(
        [string]$Path,
        [int]$Timeout = 120,
        [switch]$Parallel,
        [switch]$SkipClean
    )

    if (-not $Path) {
        Write-Host "Usage: gitt <path> [-Timeout <seconds>] [-Parallel] [-SkipClean]"
        return
    }

    try {
        $p = (Resolve-Path $Path -ErrorAction Stop).Path
    } catch {
        Write-Host "[X] Invalid path: $Path"
        return
    }

    if (Test-Path $p -PathType Leaf) {
        $p = Split-Path $p -Parent
    }

    $paths = [System.Collections.Generic.List[string]]::new()
    while ($p -and $p -ne [System.IO.Path]::GetPathRoot($p)) {
        $paths.Add($p)
        $p = Split-Path $p -Parent
    }

    $validPaths = @()
    foreach ($dir in $paths) {
        if (-not (Test-Path $dir -PathType Container)) { continue }
        if ($SkipClean -and -not (Test-GittWorkNeeded -Directory $dir)) {
            Write-Host "[SKIP] $dir (clean git repo)"
            continue
        }
        $validPaths += $dir
    }

    $total = $validPaths.Count
    if ($total -eq 0) {
        Write-Host "[DONE] Nothing to process."
        return
    }

    $errors = @()
    $done = 0

    if ($Parallel) {
        $maxConcurrent = 3
        Write-Host "[gitt] Parallel mode: up to $maxConcurrent concurrent processes, $total dirs (timeout: ${Timeout}s each)"
        $active = [System.Collections.Generic.List[object]]::new()
        $index = 0

        while ($index -lt $total -or $active.Count -gt 0) {
            while ($index -lt $total -and $active.Count -lt $maxConcurrent) {
                $dir = $validPaths[$index]
                Write-Host "`n[$($index + 1)/$total] Processing: $dir (timeout: ${Timeout}s)"
                $active.Add((Start-GititProcess -Directory $dir))
                $index++
            }

            for ($i = $active.Count - 1; $i -ge 0; $i--) {
                $state = $active[$i]
                $elapsed = ((Get-Date) - $state.StartedAt).TotalSeconds
                if ($state.Process.HasExited) {
                    $result = Complete-GititProcess -State $state
                    $done++
                    if ($result.Success) {
                        Write-Host "[OK] $($result.Directory) ($done/$total)"
                    } else {
                        Write-Host "[ERR] $($result.Directory) exited with code $($result.ExitCode)"
                        $errors += "ERROR: $($result.Directory) - exit code $($result.ExitCode)"
                    }
                    $active.RemoveAt($i)
                } elseif ($elapsed -ge $Timeout) {
                    Stop-GititProcess -State $state
                    $done++
                    Write-Host "[TIMEOUT] $($state.Directory) exceeded ${Timeout}s - skipping"
                    $errors += "TIMEOUT: $($state.Directory)"
                    $active.RemoveAt($i)
                }
            }

            Write-Progress -Activity "gitt -Parallel" -Status "$done/$total done" -PercentComplete ([int](($done / $total) * 100))
            Start-Sleep -Milliseconds 250
        }

        Write-Progress -Activity "gitt -Parallel" -Completed
    } else {
        for ($i = 0; $i -lt $total; $i++) {
            $dir = $validPaths[$i]
            Write-Progress -Activity "gitt" -Status "[$($i + 1)/$total] $dir" -PercentComplete ([int](($i / $total) * 100))
            Write-Host "`n[$($i + 1)/$total] Processing: $dir (timeout: ${Timeout}s)"
            try {
                $result = Invoke-GititProcess -Directory $dir -Timeout $Timeout
                $done++
                if ($result.TimedOut) {
                    Write-Host "[TIMEOUT] $dir exceeded ${Timeout}s - skipping"
                    $errors += "TIMEOUT: $dir"
                } elseif (-not $result.Success) {
                    Write-Host "[ERR] $dir exited with code $($result.ExitCode)"
                    $errors += "ERROR: $dir - exit code $($result.ExitCode)"
                } else {
                    Write-Host "[OK] $dir"
                }
            } catch {
                $done++
                Write-Host "[ERR] $dir - $_"
                $errors += "ERROR: $dir - $_"
            }
        }
        Write-Progress -Activity "gitt" -Completed
    }

    Write-Host "`n[DONE] Processed $done/$total directories."
    if ($errors.Count -gt 0) {
        Write-Host "[ERRORS]:"
        $errors | ForEach-Object { Write-Host "  $_" }
        $global:LASTEXITCODE = 1
    } else {
        $global:LASTEXITCODE = 0
    }
}

& $__extractedCommandName @__extractedArgs