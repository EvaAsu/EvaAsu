# EvaAsu - Beyond Digital.

A Windows optimizer with a purple GUI: performance, gaming, network, **low RAM**, privacy, aesthetics and maintenance.
Every tweak is optional, explained, and reversible (Undo mode + restore point).
The window supports **English and Arabic** (RTL). Use the language button in the title bar; your choice is remembered.

## Run it

Open PowerShell and paste (pinned to a release, replace `USERNAME`):

```powershell
irm https://raw.githubusercontent.com/EvaAsu/EvaAsu/v1.0.0/install.ps1 | iex
```

Windows asks for Administrator rights, the installer verifies the SHA-256 of `EvaAsu.ps1`,
installs it to `C:\Program Files\EvaAsu\core` and opens the window.

Prefer to read first? Download `EvaAsu.ps1`, open it in a text editor, then run:
`powershell -ExecutionPolicy Bypass -File .\EvaAsu.ps1`

## Verify the file yourself

```powershell
(Get-FileHash .\EvaAsu.ps1 -Algorithm SHA256).Hash.ToLower()
```


Microsoft documentation on Defender scan CPU limits (Set-MpPreference), Microsoft's gaming-performance note on Memory Integrity,
WinUtil's tweak documentation, and public benchmarks of SysMain, Fast Startup and Memory Integrity.
Tweaks with weak or mixed evidence are labelled as such and left out of the presets.



