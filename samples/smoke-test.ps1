param(
    [string]$Bin = ""
)

$ErrorActionPreference = "Stop"
[Console]::InputEncoding  = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)

$RepoRoot = Split-Path -Parent $PSScriptRoot
Push-Location $RepoRoot

try {
    if ([string]::IsNullOrWhiteSpace($Bin)) {
        $jar = Get-ChildItem -Path "devforge-dfg-cli\target\devforge-dfg-cli-*-all.jar" -ErrorAction SilentlyContinue | Select-Object -First 1
        if (-not $jar) {
            throw "Uber-JAR not found in devforge-dfg-cli\target\. Run '.\mvnw.cmd package' first or pass -Bin <native-exe>."
        }
        $JavaExe = if ($env:JAVA_HOME -and (Test-Path "$env:JAVA_HOME\bin\java.exe")) { "$env:JAVA_HOME\bin\java.exe" } else { "java" }
        $Runner = $JavaExe
        $BaseArgs = @("-jar", $jar.FullName)
        Write-Host "Target: Uber-JAR ($($jar.Name))"
    } else {
        if (-not (Test-Path $Bin)) {
            throw "Native binary not found: $Bin"
        }
        $Runner = (Resolve-Path $Bin).Path
        $BaseArgs = @()
        Write-Host "Target: Native binary ($Runner)"
    }

    function Invoke-Dfg {
        param([string[]]$CliArgs, [string]$StdInText = $null, [switch]$AllowFailure)
        $psi = [System.Diagnostics.ProcessStartInfo]::new()
        $psi.FileName = $Runner
        foreach ($a in ($BaseArgs + $CliArgs)) {
            $psi.ArgumentList.Add($a)
        }
        $psi.RedirectStandardInput  = ($null -ne $StdInText)
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError  = $true
        $psi.StandardOutputEncoding = [System.Text.UTF8Encoding]::new($false)
        $psi.StandardErrorEncoding  = [System.Text.UTF8Encoding]::new($false)
        $psi.UseShellExecute = $false
        $psi.WorkingDirectory = $RepoRoot

        $proc = [System.Diagnostics.Process]::Start($psi)
        if ($null -ne $StdInText) {
            $utf8NoBom = [System.Text.UTF8Encoding]::new($false)
            $writer = [System.IO.StreamWriter]::new($proc.StandardInput.BaseStream, $utf8NoBom)
            $writer.Write($StdInText)
            $writer.Flush()
            $writer.Close()
        }
        $stdout = $proc.StandardOutput.ReadToEnd()
        $stderr = $proc.StandardError.ReadToEnd()
        $proc.WaitForExit()

        if (-not $AllowFailure -and $proc.ExitCode -ne 0) {
            throw "dfg failed (exit $($proc.ExitCode)) for args [$($CliArgs -join ' ')]:`n$stderr"
        }
        return [pscustomobject]@{ ExitCode = $proc.ExitCode; StdOut = $stdout; StdErr = $stderr }
    }

    # 1. --version and --help
    $ver = Invoke-Dfg -CliArgs @("--version")
    if ([string]::IsNullOrWhiteSpace($ver.StdOut)) { throw "--version produced empty output" }
    Write-Host "[OK] --version -> $($ver.StdOut.Trim())"

    $help = Invoke-Dfg -CliArgs @("--help")
    if ($help.StdOut -notmatch "convert-to" -or $help.StdOut -notmatch "render") {
        throw "--help missing expected subcommands"
    }
    Write-Host "[OK] --help"

    # 2. convert-to file (YAML -> JSON with UTF-8)
    $convYaml = Invoke-Dfg -CliArgs @("convert-to", "--to", "json", "samples/convert/sample.yaml")
    if ($convYaml.StdOut -notmatch "Città è così") { throw "UTF-8 lost in YAML -> JSON conversion" }
    Write-Host "[OK] convert-to YAML -> JSON (UTF-8)"

    # 3. convert-to properties with --infer-types
    $convProps = Invoke-Dfg -CliArgs @("convert-to", "--to", "json", "--infer-types", "samples/convert/sample.properties")
    if ($convProps.StdOut -notmatch '"port"\s*:\s*8080' -or $convProps.StdOut -notmatch '"enabled"\s*:\s*true' -or $convProps.StdOut -notmatch '"code"\s*:\s*"00123"') {
        throw "Unexpected --infer-types JSON output:`n$($convProps.StdOut)"
    }
    Write-Host "[OK] convert-to properties --infer-types -> JSON"

    # 4. convert-to pipe stdin (YAML -> TOML)
    $yamlText = Get-Content -Path "samples/convert/sample.yaml" -Raw -Encoding UTF8
    $convPipe = Invoke-Dfg -CliArgs @("convert-to", "--from", "yaml", "--to", "toml", "-") -StdInText $yamlText
    if ($convPipe.StdOut -notmatch "name\s*=\s*['""]devforge['""]") { throw "Pipe YAML -> TOML failed:`n$($convPipe.StdOut)" }
    Write-Host "[OK] convert-to pipe stdin -> TOML"

    # 5. render Pebble template with multi-data, include, --var override, and UTF-8
    $rendered = Invoke-Dfg -CliArgs @(
        "render",
        "--data", "samples/render/vars.yaml",
        "--data", "samples/render/override.json",
        "--var", "app.env=qa",
        "samples/render/service.peb"
    )
    if ($rendered.StdOut -notmatch "env=qa" -or $rendered.StdOut -notmatch "owner=DevObjs" -or $rendered.StdOut -notmatch "features=convert,render" -or $rendered.StdOut -notmatch "Città è così") {
        throw "Unexpected render output:`n$($rendered.StdOut)"
    }
    Write-Host "[OK] render Pebble (multi-data + include + --var + UTF-8)"

    # 6. Negative check: unsupported engine exits non-zero
    $bad = Invoke-Dfg -CliArgs @("render", "--engine", "unknown", "-") -StdInText "hello" -AllowFailure
    if ($bad.ExitCode -eq 0) { throw "Expected non-zero exit code for unsupported engine" }
    Write-Host "[OK] negative check (--engine unknown -> exit $($bad.ExitCode))"

    Write-Host "`nAll smoke tests passed!"
} finally {
    Pop-Location
}
