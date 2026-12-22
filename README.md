# DevForge (`dfg`) — Official Releases

**English** | [Italiano](README.it.md)

Official native binary releases and interactive browser playground for **`dfg`**, a fast cross-platform CLI for configuration conversion (`JSON`, `YAML`, `TOML`, `.properties`, `XML`), Pebble template rendering, and Kubernetes YAML manifest generation.

- **Documentation:** https://vvettigli.github.io/devobjs-devforge-releases/
- **Releases & Checksums:** https://github.com/vvettigli/devobjs-devforge-releases/releases/latest

<a href="https://codespaces.new/vvettigli/devobjs-devforge-releases" target="_blank" rel="noopener noreferrer"><img src="https://github.com/codespaces/badge.svg" alt="Open in GitHub Codespaces"></a>

---

## Direct Downloads (`v0.1.0`)

| Platform | Binary | SHA-256 Checksum |
|---|---|---|
| **Linux (`x86_64`)** | [dfg-0.1.0-linux-amd64](https://github.com/vvettigli/devobjs-devforge-releases/releases/download/v0.1.0/dfg-0.1.0-linux-amd64) | [dfg-0.1.0-linux-amd64.sha256](https://github.com/vvettigli/devobjs-devforge-releases/releases/download/v0.1.0/dfg-0.1.0-linux-amd64.sha256) |
| **macOS (`arm64`)** | [dfg-0.1.0-macos-arm64](https://github.com/vvettigli/devobjs-devforge-releases/releases/download/v0.1.0/dfg-0.1.0-macos-arm64) | [dfg-0.1.0-macos-arm64.sha256](https://github.com/vvettigli/devobjs-devforge-releases/releases/download/v0.1.0/dfg-0.1.0-macos-arm64.sha256) |
| **Windows (`x86_64`)** | [dfg-0.1.0-windows-amd64.exe](https://github.com/vvettigli/devobjs-devforge-releases/releases/download/v0.1.0/dfg-0.1.0-windows-amd64.exe) | [dfg-0.1.0-windows-amd64.exe.sha256](https://github.com/vvettigli/devobjs-devforge-releases/releases/download/v0.1.0/dfg-0.1.0-windows-amd64.exe.sha256) |

---

## Quick Try (Linux / Codespaces)

```bash
dfg --version
dfg convert-to --to json samples/convert/sample.yaml
dfg render --data samples/render/vars.yaml --data samples/render/override.json --var app.env=qa samples/render/service.peb
dfg k8s generate --name api --image nginx:1.27 --port 80 --service --ingress-host api.example.com
```
