# EvaAsu - Beyond Digital.

A Windows optimizer with a purple GUI: performance, gaming, network, **low RAM**, privacy, aesthetics and maintenance.
Every tweak is optional, explained, and reversible (Undo mode + restore point).
The window supports **English and Arabic** (RTL). Use the language button in the title bar; your choice is remembered.

## Run it

Open PowerShell and paste (pinned to a release, replace `USERNAME`):

```powershell
irm https://raw.githubusercontent.com/USERNAME/EvaAsu/v1.0.0/install.ps1 | iex
```

Windows asks for Administrator rights, the installer verifies the SHA-256 of `EvaAsu.ps1`,
installs it to `C:\Program Files\EvaAsu\core` and opens the window.

Prefer to read first? Download `EvaAsu.ps1`, open it in a text editor, then run:
`powershell -ExecutionPolicy Bypass -File .\EvaAsu.ps1`

## Verify the file yourself

```powershell
(Get-FileHash .\EvaAsu.ps1 -Algorithm SHA256).Hash.ToLower()
```

v1.0.0 SHA-256: `95b0b2c179f7ad1d0e06b587e908252db3c586161f6d24cf8e0890b5880c8fea`

## What it does NOT do

- No network calls of its own (only `winget` when you choose to install an app).
- No `Invoke-Expression`, no downloaded code, no encoded commands.
- Never disables Windows Defender, never adds Defender exclusions.
- Tweaks that lower security or can break features are marked **CAUTION** and are never part of a preset.

## For maintainers (keep users safe)

1. Turn on 2FA / passkeys for your GitHub account.
2. Settings > Rules: protect `main` (require pull request, block force-push, block deletion) and protect tags `v*`.
3. Require signed commits.
4. Publish every release with its SHA-256 here and on a second channel.
5. Always tell users to run the **pinned tag** URL, never `main`.
6. Optional: Authenticode-sign `EvaAsu.ps1` to reduce antivirus false positives.

### Optional short link (for example evaasu.com/win)

A short link is just a redirect to the pinned `install.ps1` URL. Use a **302** redirect so you can move it to each new tag.
Protect the domain like the repo: registrar 2FA, registrar lock, auto-renew, DNSSEC.
Whoever controls the domain controls what users run, so keep the pinned GitHub URL documented as the verifiable option.

## Sources used for the tweak choices

Microsoft documentation on Defender scan CPU limits (Set-MpPreference), Microsoft's gaming-performance note on Memory Integrity,
WinUtil's tweak documentation, and public benchmarks of SysMain, Fast Startup and Memory Integrity.
Tweaks with weak or mixed evidence are labelled as such and left out of the presets.

## License

MIT - see the LICENSE file.
