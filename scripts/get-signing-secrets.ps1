# get-signing-secrets.ps1
# Lay KEYSTORE_BASE64 + thong so ky mac dinh cua Android Studio (debug.keystore)
# de dung chung cho may local va GitHub Actions.
#
# Cach chay (PowerShell, trong thu muc goc project winlator-app):
#   powershell -ExecutionPolicy Bypass -File .\get-signing-secrets.ps1
# Them -SetGitHubSecrets de tu day 4 secret len GitHub bang gh CLI (neu da cai + dang nhap):
#   powershell -ExecutionPolicy Bypass -File .\get-signing-secrets.ps1 -SetGitHubSecrets
# Keystore khac mac dinh:
#   .\get-signing-secrets.ps1 -KeystorePath "D:\keys\release.jks" -KeyAlias "myalias" -StorePassword "..." -KeyPassword "..."

param(
    [string]$KeystorePath = "$env:USERPROFILE\.android\debug.keystore",
    [string]$KeyAlias = "androiddebugkey",
    [string]$StorePassword = "android",
    [string]$KeyPassword = "android",
    [string]$Repo = "thanhlongzzz/winlator-app",
    [switch]$SetGitHubSecrets
)

$ErrorActionPreference = "Stop"

if (-not (Test-Path $KeystorePath)) {
    Write-Host "Khong thay keystore: $KeystorePath" -ForegroundColor Red
    Write-Host "Mo Android Studio build/run app mot lan de no tu tao debug.keystore, roi chay lai script."
    exit 1
}

$bytes = [IO.File]::ReadAllBytes((Resolve-Path $KeystorePath))
$base64 = [Convert]::ToBase64String($bytes)

Write-Host ""
Write-Host "=== 4 GitHub Secrets (Settings > Secrets and variables > Actions) ===" -ForegroundColor Cyan
Write-Host "SIGNING_KEY_ALIAS       = $KeyAlias"
Write-Host "SIGNING_STORE_PASSWORD  = $StorePassword"
Write-Host "SIGNING_KEY_PASSWORD    = $KeyPassword"
Write-Host "KEYSTORE_BASE64         = ($($base64.Length) ky tu, da copy vao clipboard)"
$base64 | Set-Clipboard

# Ghi ra file de dan tay neu can (khong commit file nay)
$base64 | Out-File -FilePath "keystore-base64.txt" -Encoding ascii -NoNewline
Write-Host "Da ghi keystore-base64.txt (xoa sau khi them secret, dung commit)."

# Tao keystore.properties cho build local (da co trong .gitignore)
$propsPath = Join-Path (Get-Location) "keystore.properties"
$escapedPath = (Resolve-Path $KeystorePath).Path -replace '\\', '/'
@"
storeFile=$escapedPath
storePassword=$StorePassword
keyAlias=$KeyAlias
keyPassword=$KeyPassword
"@ | Out-File -FilePath $propsPath -Encoding ascii
Write-Host "Da ghi $propsPath cho Android Studio/Gradle local."

if ($SetGitHubSecrets) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) {
        Write-Host "Chua cai gh CLI, bo qua day secret tu dong." -ForegroundColor Yellow
        exit 0
    }
    Write-Host "Dang day secrets len $Repo ..."
    $base64 | gh secret set KEYSTORE_BASE64 --repo $Repo
    $StorePassword | gh secret set SIGNING_STORE_PASSWORD --repo $Repo
    $KeyAlias | gh secret set SIGNING_KEY_ALIAS --repo $Repo
    $KeyPassword | gh secret set SIGNING_KEY_PASSWORD --repo $Repo
    Write-Host "Xong. Push mot commit hoac chay workflow tay de kiem chung." -ForegroundColor Green
}
