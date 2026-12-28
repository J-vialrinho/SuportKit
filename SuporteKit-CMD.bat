@echo off
setlocal EnableExtensions

chcp 65001 >nul
pushd "%~dp0" >nul 2>&1
title SuporteKit CMD - Iniciando...

set "ROOT_DIR=%~dp0"
set "PS_SCRIPT=%ROOT_DIR%app\SuporteKit.ps1"

if not exist "%PS_SCRIPT%" (
    echo [ERRO] Arquivo principal nao encontrado:
    echo        "%PS_SCRIPT%"
    echo.
    pause
    exit /b 1
)

:: Verifica privilegios de Administrador
net session >nul 2>&1
if errorlevel 1 goto :elevate

:: Ja e Administrador: abre o menu no PowerShell e fecha o .bat
start "SuporteKit - Central de Suporte Windows" powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PS_SCRIPT%" %*
exit /b 0

:elevate
set "RAW_ARGS=%*"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "try { $a = @('-NoProfile','-ExecutionPolicy','Bypass','-File', ('\"' + $env:PS_SCRIPT + '\"')); if ($env:RAW_ARGS) { $a += ($env:RAW_ARGS -split '\s+') }; Start-Process -FilePath 'powershell.exe' -ArgumentList $a -Verb RunAs -ErrorAction Stop; exit 0 } catch { exit 1 }"
if errorlevel 1 (
    echo [ERRO] Nao foi possivel elevar privilegios. Execute manualmente como Administrador.
    pause
    exit /b 1
)
exit /b 0
