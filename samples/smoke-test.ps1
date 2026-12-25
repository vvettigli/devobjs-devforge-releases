param(
    [string]$Bin = "",
    [switch]$Offline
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

    # 6. k8s generate from descriptive file + runtime --defaults override
    $k8sOut = Invoke-Dfg -CliArgs @(
        "k8s", "generate",
        "-f", "samples/k8s/app.yaml",
        "--defaults", "samples/k8s/custom-defaults.yaml"
    )
    if ($k8sOut.StdOut -notmatch "kind:\s*""?Deployment""?" -or $k8sOut.StdOut -notmatch "platform-team" -or $k8sOut.StdOut -notmatch "Exact") {
        throw "Unexpected k8s generate output:`n$($k8sOut.StdOut)"
    }
    Write-Host "[OK] k8s generate (-f + --defaults)"

    # 7. k8s validate (pipe generated multi-document YAML with --strict --offline)
    $k8sVal = Invoke-Dfg -CliArgs @("k8s", "validate", "--strict", "--offline", "-") -StdInText $k8sOut.StdOut
    if ($k8sVal.StdOut -notmatch "4 total, 4 valid, 0 invalid, 0 skipped") {
        throw "Unexpected k8s validate output:`n$($k8sVal.StdOut)"
    }
    Write-Host "[OK] k8s validate (--strict --offline -)"

    $k8sValJson = Invoke-Dfg -CliArgs @("k8s", "validate", "--strict", "--offline", "--output", "json", "-") -StdInText $k8sOut.StdOut
    if ($k8sValJson.StdOut -notmatch '"valid"\s*:\s*4' -or $k8sValJson.StdOut -notmatch '"invalid"\s*:\s*0') {
        throw "Unexpected k8s validate JSON output:`n$($k8sValJson.StdOut)"
    }
    Write-Host "[OK] k8s validate (--output json)"

    # 7b. k8s stack (-f stack.yaml -> stdout + --output-dir)
    $stackOut = Invoke-Dfg -CliArgs @("k8s", "stack", "-f", "samples/k8s/stack.yaml")
    if ($stackOut.StdOut -notmatch "kind:\s*""?Secret""?" -or $stackOut.StdOut -notmatch "APP_MODE") {
        throw "Unexpected k8s stack output:`n$($stackOut.StdOut)"
    }
    $stackDir = Join-Path ([System.IO.Path]::GetTempPath()) ("dfg-stack-" + [System.Guid]::NewGuid().ToString("N"))
    try {
        $null = Invoke-Dfg -CliArgs @("k8s", "stack", "-f", "samples/k8s/stack.yaml", "--output-dir", $stackDir)
        foreach ($sf in @("01-configmap-web-config.yaml", "02-secret-web-secret.yaml", "03-deployment-web-app.yaml", "04-service-web-svc.yaml", "05-ingress-web-ingress.yaml")) {
            if (-not (Test-Path (Join-Path $stackDir $sf))) {
                throw "Expected stack output file missing: $sf"
            }
        }
    } finally {
        if (Test-Path $stackDir) { Remove-Item -Recurse -Force $stackDir }
    }
    Write-Host "[OK] k8s stack (-f + --output-dir)"

    # 8. Online schema download + local cache check (disabled with -Offline)
    if ($Offline) {
        Write-Host "[SKIP] k8s validate online schema download (-Offline)"
    } else {
        $tempCache = Join-Path ([System.IO.Path]::GetTempPath()) ("dfg-smoke-cache-" + [System.Guid]::NewGuid().ToString("N"))
        try {
            $nsYaml = "apiVersion: v1`nkind: Namespace`nmetadata:`n  name: smoke-ns`n"
            $k8sOnline = Invoke-Dfg -CliArgs @("k8s", "validate", "--strict", "--cache-dir", $tempCache, "-") -StdInText $nsYaml
            if ($k8sOnline.StdOut -notmatch "1 total, 1 valid, 0 invalid, 0 skipped") {
                throw "Unexpected online k8s validate output:`n$($k8sOnline.StdOut)"
            }
            $cachedSchema = Join-Path $tempCache "v1.31.0-standalone-strict\namespace-v1.json"
            if (-not (Test-Path $cachedSchema)) {
                throw "Expected downloaded schema to be cached at: $cachedSchema"
            }
            Write-Host "[OK] k8s validate online schema download + cache (namespace-v1.json)"
        } finally {
            if (Test-Path $tempCache) {
                Remove-Item -Path $tempCache -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
    }

    # 9. secret, encode/decode, and cert create (X.509 PEM + PKCS#12)
    $sec = Invoke-Dfg -CliArgs @("secret", "--type", "hex", "--length", "16", "--output", "json")
    if ($sec.StdOut -notmatch '"type"\s*:\s*"hex"' -or $sec.StdOut -notmatch '"value"\s*:\s*"[0-9a-f]{32}"') {
        throw "Unexpected secret output:`n$($sec.StdOut)"
    }
    Write-Host "[OK] secret (--type hex --length 16 --output json)"

    $enc = Invoke-Dfg -CliArgs @("encode", "--codec", "base64url", "--no-padding", "-") -StdInText "Città è così"
    $dec = Invoke-Dfg -CliArgs @("decode", "--codec", "base64url", "-") -StdInText $enc.StdOut
    if ($dec.StdOut -ne "Città è così") {
        throw "Unexpected encode/decode round-trip output: $($dec.StdOut)"
    }
    Write-Host "[OK] encode/decode (--codec base64url UTF-8 round-trip)"

    $tempCertDir = Join-Path ([System.IO.Path]::GetTempPath()) ("dfg-smoke-cert-" + [System.Guid]::NewGuid().ToString("N"))
    try {
        $certOut = Invoke-Dfg -CliArgs @(
            "cert", "create",
            "--cn", "localhost",
            "--san", "DNS:localhost",
            "--san", "IP:127.0.0.1",
            "--pkcs12",
            "--p12-password", "changeit",
            "--out-dir", $tempCertDir
        )
        foreach ($f in @("tls.key", "tls.pub", "tls.crt", "tls.p12")) {
            if (-not (Test-Path (Join-Path $tempCertDir $f))) {
                throw "Expected generated cert file missing: $f"
            }
        }
        Write-Host "[OK] cert create (PEM + PKCS#12)"
    } finally {
        if (Test-Path $tempCertDir) {
            Remove-Item -Path $tempCertDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    # 9b. Unified --options-file and @<path> argument file
    $tempOptsFile = Join-Path ([System.IO.Path]::GetTempPath()) ("dfg-smoke-opts-" + [System.Guid]::NewGuid().ToString("N") + ".yaml")
    $tempArgsFile = Join-Path ([System.IO.Path]::GetTempPath()) ("dfg-smoke-args-" + [System.Guid]::NewGuid().ToString("N") + ".txt")
    try {
        Set-Content -Path $tempOptsFile -Value "type: hex`nlength: 8`noutput: json`n" -Encoding UTF8
        $secOpts = Invoke-Dfg -CliArgs @("secret", "--options-file", $tempOptsFile)
        if ($secOpts.StdOut -notmatch '"value"\s*:\s*"[0-9a-f]{16}"') {
            throw "Unexpected secret --options-file output:`n$($secOpts.StdOut)"
        }
        Write-Host "[OK] secret (--options-file)"

        Set-Content -Path $tempArgsFile -Value "--type`nhex`n--length`n8`n--output`njson`n" -Encoding UTF8
        $secAt = Invoke-Dfg -CliArgs @("secret", "@$tempArgsFile")
        if ($secAt.StdOut -notmatch '"value"\s*:\s*"[0-9a-f]{16}"') {
            throw "Unexpected secret @args output:`n$($secAt.StdOut)"
        }
        Write-Host "[OK] secret (@args file)"

    # 9c. semantic diff (equivalent cross-format -> exit 0, diff -> exit 1 + JSON)
    $diffEq = Invoke-Dfg -CliArgs @("diff", "samples/convert/sample.yaml", "samples/convert/sample.yaml")
    if ($diffEq.StdOut.Trim().Length -ne 0) {
        throw "Expected empty diff for identical files, got:`n$($diffEq.StdOut)"
    }
    $diffTemp = Join-Path ([System.IO.Path]::GetTempPath()) ("dfg-diff-" + [System.Guid]::NewGuid().ToString("N") + ".json")
    try {
        '{"name":"devforge-changed","port":"8080"}' | Set-Content -Path $diffTemp -Encoding UTF8
        $diffOut = Invoke-Dfg -CliArgs @("diff", "--output", "json", "--no-fail-on-diff", "samples/convert/sample.yaml", $diffTemp)
        if ($diffOut.StdOut -notmatch '"hasChanges"\s*:\s*true') {
            throw "Expected hasChanges=true in diff JSON output:`n$($diffOut.StdOut)"
        }
    } finally {
        if (Test-Path $diffTemp) { Remove-Item -Force $diffTemp }
    }
    Write-Host "[OK] diff (semantic + --output json)"
    } finally {
        Remove-Item -Path $tempOptsFile, $tempArgsFile -Force -ErrorAction SilentlyContinue
    }

    # 10. Negative checks: unsupported engine (exit 2), invalid k8s manifest (exit 1), malformed decode (exit 1)
    $bad = Invoke-Dfg -CliArgs @("render", "--engine", "unknown", "-") -StdInText "hello" -AllowFailure
    if ($bad.ExitCode -eq 0) { throw "Expected non-zero exit code for unsupported engine" }
    Write-Host "[OK] negative check (--engine unknown -> exit $($bad.ExitCode))"

    $badK8s = Invoke-Dfg -CliArgs @("k8s", "validate", "--strict", "--offline", "-") -StdInText "apiVersion: apps/v1`nkind: Deployment`nmetadata:`n  name: bad`nspec:`n  replicas: `"two`"`n" -AllowFailure
    if ($badK8s.ExitCode -ne 1) { throw "Expected exit code 1 for invalid k8s manifest, got $($badK8s.ExitCode)" }
    Write-Host "[OK] negative check (k8s validate invalid -> exit $($badK8s.ExitCode))"

    $badDec = Invoke-Dfg -CliArgs @("decode", "--codec", "hex", "not-hex") -AllowFailure
    if ($badDec.ExitCode -ne 1) { throw "Expected exit code 1 for malformed decode, got $($badDec.ExitCode)" }
    Write-Host "[OK] negative check (decode malformed hex -> exit $($badDec.ExitCode))"

    Write-Host "`nAll smoke tests passed!"
} finally {
    Pop-Location
}
