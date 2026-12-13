# Windows installers

The release workflow publishes an Inno Setup x64 installer (`.exe`), a signed
MSIX (`.msix`), and the matching public signing certificate (`.cer`). The EXE
installs per-user without administrator privileges. The CI-generated MSIX test
certificate changes on each release; import the certificate shipped beside that
MSIX into the current-user root store before installing:

```powershell
Import-Certificate -FilePath .\tomatolog-msix.cer -CertStoreLocation Cert:\CurrentUser\TrustedPeople
Add-AppxPackage -Path .\tomatolog-v0.0.22-windows-x64.msix
```

The MSIX identity and publisher subject remain stable (`com.mawj.tomatolog`,
`CN=Tomatolog`); the certificate is deliberately not a long-lived signing key.
