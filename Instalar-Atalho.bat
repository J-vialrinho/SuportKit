@echo off
setlocal EnableExtensions

chcp 65001 >nul
pushd "%~dp0" >nul 2>&1
title SuporteKit - Criar Atalho

set "ROOT_DIR=%~dp0"
set "APP_DIR=%ROOT_DIR%app\"
set "BAT_GUI=%APP_DIR%SuporteKit.GUI.bat"
set "ICO_PATH=%APP_DIR%SuporteKit.ico"
set "LNK_PATH=%ROOT_DIR%SuporteKit.lnk"

if not exist "%BAT_GUI%" (
    echo [ERRO] Nao encontrado: "%BAT_GUI%"
    pause
    exit /b 1
)

powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { $w = New-Object -ComObject WScript.Shell; $s = $w.CreateShortcut($env:LNK_PATH); $s.TargetPath = $env:BAT_GUI; $s.WorkingDirectory = $env:ROOT_DIR; $s.WindowStyle = 7; if (Test-Path -LiteralPath $env:ICO_PATH) { $s.IconLocation = ($env:ICO_PATH + ',0') }; $s.Description = 'SuporteKit - Central de Suporte Windows (GUI)'; $s.Save(); Write-Host ('[OK] Atalho atualizado: ' + $env:LNK_PATH) -ForegroundColor Green; Write-Host ('     Destino: ' + $env:BAT_GUI) -ForegroundColor Gray; exit 0 } catch { Write-Host ('[ERRO] ' + $_.Exception.Message) -ForegroundColor Red; exit 1 }"

echo.
pause
exit /b 0
