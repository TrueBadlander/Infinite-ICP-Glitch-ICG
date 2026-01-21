# Font Setup Script for Next.js
# This script copies the font file to the correct location

$sourceFile = "fonts\Bad Signal.otf"
$destDir = "app\fonts"
$destFile = "app\fonts\BadSignal.otf"

Write-Host "Setting up font file..."
Write-Host ""

# Create directory if it doesn't exist
if (-not (Test-Path $destDir)) {
    New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    Write-Host "Created directory: $destDir"
} else {
    Write-Host "Directory already exists: $destDir"
}

# Check if source file exists
if (Test-Path $sourceFile) {
    # Copy and rename the file (remove space from filename)
    Copy-Item $sourceFile -Destination $destFile -Force
    Write-Host "Copied font file to: $destFile"
    Write-Host ""
    Write-Host "SUCCESS! Font file is now in the correct location."
    Write-Host "Please restart your Next.js dev server."
} else {
    Write-Host "ERROR: Source file not found: $sourceFile"
    Write-Host "Please make sure the font file exists in the fonts directory."
    exit 1
}

# Verify the file was copied
if (Test-Path $destFile) {
    Write-Host ""
    Write-Host "Verification: Font file exists at destination."
} else {
    Write-Host ""
    Write-Host "WARNING: File copy may have failed. Please check manually."
}
