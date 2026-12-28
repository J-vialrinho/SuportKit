@echo off
setlocal EnableExtensions

chcp 65001 >nul
pushd "%~dp0" >nul 2>&1
set "APP_DIR=%~dp0"
set "GUI_SCRIPT=%APP_DIR%SuporteKit.GUI.ps1"

if not exist "%GUI_SCRIPT%" (
    echo [ERRO] Arquivo da interface grafica nao encontrado:
    echo        "%GUI_SCRIPT%"
    pause
    exit /b 1
)

net session >nul 2>&1
if errorlevel 1 goto :elevate

:: Ja e Administrador: abre a GUI em STA sem console de fundo e fecha o .bat
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "%GUI_SCRIPT%" %*
exit /b 0

:elevate
set "RAW_ARGS=%*"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { $a = @('-NoProfile','-ExecutionPolicy','Bypass','-STA','-WindowStyle','Hidden','-File', ('\"' + $env:GUI_SCRIPT + '\"')); if ($env:RAW_ARGS) { $a += ($env:RAW_ARGS -split '\s+') }; Start-Process -FilePath 'powershell.exe' -ArgumentList $a -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }"
if errorlevel 1 (
    echo [ERRO] Nao foi possivel elevar privilegios. Execute manualmente como Administrador.
    pause
    exit /b 1
)
exit /b 0
