<#
.SYNOPSIS
    HardwareModule.ps1 - Saúde de hardware, drivers, reboot pendente, limpeza segura e ponto de restauração.
#>

# ==============================================================================
# Helper: Oferta de Ponto de Restauração antes de ações invasivas
# ==============================================================================
function New-SupportRestorePoint {
    param(
        [string]$Description = "SuporteKit_$(Get-Date -Format 'yyyyMMdd_HHmm')"
    )
    if ($DryRun) {
        Write-DryMsg "Criaria ponto de restauração do Windows: Checkpoint-Computer -Description '$Description' -RestorePointType 'MODIFY_SETTINGS'"
        Write-AuditLog -Action 'Ponto de restauração' -Result 'Simulado' -Details $Description
        return $true
    }

    try {
        Write-Info "Criando ponto de restauração '$Description'..."
        Checkpoint-Computer -Description $Description -RestorePointType 'MODIFY_SETTINGS' -ErrorAction Stop
        Write-Ok "Ponto de restauração criado com sucesso: $Description"
        Write-AuditLog -Action 'Ponto de restauração' -Result 'Sucesso' -Details $Description
        return $true
    } catch {
        Write-WarnMsg "Não foi possível criar ponto de restauração (verifique se a Proteção do Sistema está ativa no C: ou se já foi criado um nas últimas 24h): $($_.Exception.Message)"
        Write-AuditLog -Action 'Ponto de restauração' -Result 'Aviso' -Details $_.Exception.Message
        return $false
    }
}

function Offer-RestorePoint {
    param(
        [Parameter(Mandatory)][string]$Context
    )
    if (Confirm-Action -Prompt "Deseja criar um Ponto de Restauração antes de '$Context'?") {
        $desc = "SuporteKit_$($Context -replace '[^a-zA-Z0-9_-]', '_')"
        $null = New-SupportRestorePoint -Description $desc
    }
}

# ==============================================================================
# Coleta estruturada de Saúde de Hardware (Disco SMART + Bateria)
# ==============================================================================
function Get-HardwareHealthData {
    $disks = @()
    try {
        $phys = Get-PhysicalDisk -ErrorAction Stop
        foreach ($d in $phys) {
            $rel = $null
            try {
                $rel = $d | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
            } catch {}

            $disks += [PSCustomObject]@{
                Nome             = $d.FriendlyName
                Tipo             = "$($d.MediaType)"
                Barramento       = "$($d.BusType)"
                TamanhoGB        = [math]::Round($d.Size / 1GB, 1)
                StatusSaude      = "$($d.HealthStatus)"
                Operacional      = ($d.OperationalStatus -join ', ')
                TemperaturaC     = if ($rel -and $null -ne $rel.Temperature) { $rel.Temperature } else { 'N/D' }
                DesgastePct      = if ($rel -and $null -ne $rel.Wear)        { "$($rel.Wear)%" }  else { 'N/D' }
                ErrosLeitura     = if ($rel -and $null -ne $rel.ReadErrorsTotal)  { $rel.ReadErrorsTotal }  else { 'N/D' }
                ErrosEscrita     = if ($rel -and $null -ne $rel.WriteErrorsTotal) { $rel.WriteErrorsTotal } else { 'N/D' }
            }
        }
    } catch {
        # Fallback simples caso Storage cmdlets não estejam disponíveis
        $disks = @([PSCustomObject]@{
            Nome = 'Indisponível'; Tipo = 'N/D'; Barramento = 'N/D'; TamanhoGB = 0
            StatusSaude = "Erro: $($_.Exception.Message)"; Operacional = 'N/D'
            TemperaturaC = 'N/D'; DesgastePct = 'N/D'; ErrosLeitura = 'N/D'; ErrosEscrita = 'N/D'
        })
    }

    $batteries = @()
    $hasBattery = $false
    try {
        $bats = Get-CimInstance -ClassName Win32_Battery -ErrorAction SilentlyContinue
        if ($bats) {
            $hasBattery = $true
            foreach ($b in $bats) {
                $batteries += [PSCustomObject]@{
                    Nome              = $b.Name
                    Status            = $b.Status
                    CargaPct          = $b.EstimatedChargeRemaining
                    DesignCapacity    = if ($b.DesignCapacity) { "$($b.DesignCapacity) mWh" } else { 'N/D' }
                    FullCharge        = if ($b.FullChargeCapacity) { "$($b.FullChargeCapacity) mWh" } else { 'N/D' }
                }
            }
        }
    } catch {}

    return [PSCustomObject]@{
        Discos     = @($disks)
        TemBateria = $hasBattery
        Baterias   = @($batteries)
    }
}

function Invoke-HardwareHealth {
    Write-Section 'Saúde de Hardware (Disco SMART + Bateria)'

    if ($DryRun) {
        Write-DryMsg 'Consultaria saúde física e SMART dos discos via Get-PhysicalDisk e Get-StorageReliabilityCounter.'
        Write-DryMsg 'Verificaria presença de bateria (Win32_Battery) e, se notebook, geraria powercfg /batteryreport em reports\.'
        Write-AuditLog -Action '[H] Saúde de hardware' -Result 'Simulado' -Details 'Modo DryRun'
        return
    }

    try {
        Write-Info 'Coletando status SMART / confiabilidade dos discos...'
        $hw = Get-HardwareHealthData

        Write-Host "`n--- Discos Físicos / SMART ---" -ForegroundColor White
        $hw.Discos | Format-Table Nome, Tipo, TamanhoGB, StatusSaude, TemperaturaC, DesgastePct, ErrosLeitura, ErrosEscrita -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

        $unhealthy = @($hw.Discos | Where-Object { $_.StatusSaude -ne 'Healthy' })
        if ($unhealthy.Count -gt 0) {
            Write-WarnMsg "Atenção: $($unhealthy.Count) disco(s) com status diferente de 'Healthy'!"
        } else {
            Write-Ok 'Todos os discos reportaram status Healthy.'
        }

        if ($hw.TemBateria) {
            Write-Host "`n--- Bateria Detectada ---" -ForegroundColor White
            $hw.Baterias | Format-Table Nome, Status, CargaPct, DesignCapacity, FullCharge -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

            Initialize-Directory -Path $Script:ReportDir
            $batReport = Join-Path $Script:ReportDir "Bateria_$($Script:HostName)_$(Get-Date -Format 'yyyyMMdd_HHmmss').html"
            Write-Info 'Gerando relatório detalhado de bateria (powercfg /batteryreport)...'
            & powercfg.exe /batteryreport /output "$batReport" | Out-Null
            if (Test-Path -LiteralPath $batReport) {
                Write-Ok "Relatório de bateria gerado em: $batReport"
            } else {
                Write-WarnMsg 'powercfg /batteryreport não gerou o arquivo esperado.'
            }
        } else {
            Write-Info 'Nenhuma bateria detectada (desktop/VM).'
        }

        Write-AuditLog -Action '[H] Saúde de hardware' -Result 'Sucesso' -Details "Discos=$($hw.Discos.Count) | Bateria=$($hw.TemBateria)"
    } catch {
        Write-ErrMsg "Falha ao checar saúde de hardware: $($_.Exception.Message)"
        Write-AuditLog -Action '[H] Saúde de hardware' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Coleta estruturada de Drivers com erro e Reinicialização Pendente
# ==============================================================================
function Get-DriversAndRebootData {
    $badDevices = @()
    try {
        $badDevices = Get-PnpDevice -ErrorAction Stop |
            Where-Object { $_.Status -ne 'OK' -and $_.Class -ne 'SoftwareDevice' -and $_.Present -eq $true } |
            Select-Object FriendlyName, Class, Status, Problem, InstanceId |
            Sort-Object Class, FriendlyName
    } catch {
        $badDevices = @()
    }

    $rebootReasons = @()
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') {
        $rebootReasons += 'Component Based Servicing (RebootPending)'
    }
    if (Test-Path -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        $rebootReasons += 'Windows Update (RebootRequired)'
    }
    try {
        $sm = Get-ItemProperty -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name 'PendingFileRenameOperations' -ErrorAction SilentlyContinue
        if ($sm -and $sm.PendingFileRenameOperations) {
            $rebootReasons += 'PendingFileRenameOperations (arquivos pendentes)'
        }
    } catch {}

    return [PSCustomObject]@{
        DispositivosComErro   = @($badDevices)
        ReinicializacaoPend   = ($rebootReasons.Count -gt 0)
        MotivosRebootPendente = @($rebootReasons)
    }
}

function Invoke-DriversAndRebootCheck {
    Write-Section 'Drivers com Problema e Reinicialização Pendente'

    if ($DryRun) {
        Write-DryMsg 'Consultaria dispositivos com erro via Get-PnpDevice (Status != OK e Present = True).'
        Write-DryMsg 'Verificaria chaves de registro RebootPending, RebootRequired e PendingFileRenameOperations.'
        Write-AuditLog -Action '[D] Drivers e reboot pendente' -Result 'Simulado' -Details 'Modo DryRun'
        return
    }

    try {
        $data = Get-DriversAndRebootData

        Write-Host "`n--- Reinicialização Pendente ---" -ForegroundColor White
        if ($data.ReinicializacaoPend) {
            Write-WarnMsg 'SIM — Há reinicialização pendente no Windows!'
            foreach ($r in $data.MotivosRebootPendente) {
                Write-Host "  • $r" -ForegroundColor Yellow
            }
        } else {
            Write-Ok 'Nenhuma reinicialização pendente detectada.'
        }

        Write-Host "`n--- Dispositivos com Problema (Gerenciador de Dispositivos) ---" -ForegroundColor White
        if ($data.DispositivosComErro.Count -gt 0) {
            $data.DispositivosComErro | Format-Table FriendlyName, Class, Status, Problem -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
        } else {
            Write-Ok 'Nenhum dispositivo presente com erro encontrado.'
        }

        Write-AuditLog -Action '[D] Drivers e reboot pendente' -Result 'Sucesso' -Details "Erros=$($data.DispositivosComErro.Count) | RebootPend=$($data.ReinicializacaoPend)"
    } catch {
        Write-ErrMsg "Falha ao checar drivers/reboot: $($_.Exception.Message)"
        Write-AuditLog -Action '[D] Drivers e reboot pendente' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Limpeza segura de temporários e cache
# ==============================================================================
function Get-FolderSizeBytes {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return 0L }
    try {
        $sum = (Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        if ($null -eq $sum) { return 0L }
        return [int64]$sum
    } catch {
        return 0L
    }
}

function Format-Bytes {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N2} MB' -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ('{0:N2} KB' -f ($Bytes / 1KB)) }
    return "$Bytes B"
}

function Invoke-SafeCleanup {
    Write-Section 'Limpeza Segura de Temporários e Cache'

    $targets = @(
        @{ Id = '1'; Name = 'Temporários do usuário (%TEMP%)';        Path = $env:TEMP;                                 IsWU = $false; IsBin = $false }
        @{ Id = '2'; Name = 'Temporários do sistema (Windows\Temp)';   Path = 'C:\Windows\Temp';                       IsWU = $false; IsBin = $false }
        @{ Id = '3'; Name = 'Cache do Windows Update (Download)';      Path = 'C:\Windows\SoftwareDistribution\Download'; IsWU = $true;  IsBin = $false }
        @{ Id = '4'; Name = 'Lixeira do Windows';                      Path = '';                                      IsWU = $false; IsBin = $true  }
    )

    Write-Info 'Calculando espaço ocupável...'
    $rows = foreach ($t in $targets) {
        $bytes = 0L
        if ($t.IsBin) {
            try {
                $rb = (New-Object -ComObject Shell.Application).NameSpace(0xA)
                if ($rb) {
                    foreach ($item in $rb.Items()) {
                        $bytes += [int64]$item.Size
                    }
                }
            } catch { $bytes = 0L }
        } else {
            $bytes = Get-FolderSizeBytes -Path $t.Path
        }
        [PSCustomObject]@{
            Opcao   = "[$($t.Id)]"
            Item    = $t.Name
            Caminho = if ($t.IsBin) { 'Shell Recycle Bin' } else { $t.Path }
            Tamanho = Format-Bytes -Bytes $bytes
            Bytes   = $bytes
            Meta    = $t
        }
    }

    $rows | Format-Table Opcao, Item, Tamanho, Caminho -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
    $totalAll = ($rows | Measure-Object -Property Bytes -Sum).Sum
    Write-Host ("  Total estimado disponível: {0}" -f (Format-Bytes -Bytes $totalAll)) -ForegroundColor Cyan

    Write-Host ''
    Write-Host '  Digite os números separados por vírgula (ex.: 1,2), T para todos, ou ENTER para cancelar.' -ForegroundColor Gray
    $sel = (Read-Host '  O que deseja limpar?').Trim().ToUpper()
    if ([string]::IsNullOrWhiteSpace($sel)) {
        Write-Info 'Limpeza cancelada.'
        return
    }

    $chosen = if ($sel -eq 'T') {
        $rows
    } else {
        $ids = $sel -split '[,;\s]+' | Where-Object { $_ -in @('1', '2', '3', '4') } | Select-Object -Unique
        $rows | Where-Object { $ids -contains $_.Meta.Id }
    }

    if (-not $chosen -or @($chosen).Count -eq 0) {
        Write-WarnMsg 'Nenhum item válido selecionado.'
        return
    }

    $chosenBytes = (@($chosen) | Measure-Object -Property Bytes -Sum).Sum
    Write-WarnMsg ("Serão limpos {0} item(ns), liberando aproximadamente {1}." -f @($chosen).Count, (Format-Bytes -Bytes $chosenBytes))

    if (-not (Confirm-Action -Prompt 'Confirma a limpeza dos itens selecionados?' -RequireSim)) {
        Write-Info 'Operação cancelada pelo usuário.'
        Write-AuditLog -Action '[L] Limpeza segura' -Result 'Cancelado' -Details 'Confirmação SIM não fornecida'
        return
    }

    Offer-RestorePoint -Context 'Limpeza_Temporarios'

    $hasWU = (@($chosen | Where-Object { $_.Meta.IsWU }).Count -gt 0)
    try {
        if ($hasWU) {
            Invoke-PlannedStep -Description 'Parando serviços wuauserv e BITS para limpar cache do Windows Update...' `
                -CommandDisplay 'Stop-Service wuauserv, BITS -Force' `
                -ScriptBlock {
                    Stop-Service -Name 'wuauserv' -Force -ErrorAction SilentlyContinue
                    Stop-Service -Name 'BITS' -Force -ErrorAction SilentlyContinue
                } | Out-Null
        }

        foreach ($item in @($chosen)) {
            $meta = $item.Meta
            if ($meta.IsBin) {
                Invoke-PlannedStep -Description "Esvaziando Lixeira ($($item.Tamanho))..." `
                    -CommandDisplay 'Clear-RecycleBin -Force -ErrorAction SilentlyContinue' `
                    -ScriptBlock {
                        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
                        Write-Ok 'Lixeira esvaziada.'
                    } | Out-Null
            } else {
                Invoke-PlannedStep -Description "Limpando $($meta.Name) ($($item.Tamanho))..." `
                    -CommandDisplay "Remove-Item -LiteralPath '$($meta.Path)\*' -Recurse -Force -ErrorAction SilentlyContinue" `
                    -ScriptBlock {
                        if (Test-Path -LiteralPath $meta.Path) {
                            Get-ChildItem -LiteralPath $meta.Path -Force -ErrorAction SilentlyContinue |
                                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
                        }
                        Write-Ok "Concluído: $($meta.Name)"
                    } | Out-Null
            }
        }

        if ($hasWU) {
            Invoke-PlannedStep -Description 'Reiniciando serviços wuauserv e BITS...' `
                -CommandDisplay 'Start-Service BITS, wuauserv' `
                -ScriptBlock {
                    Start-Service -Name 'BITS' -ErrorAction SilentlyContinue
                    Start-Service -Name 'wuauserv' -ErrorAction SilentlyContinue
                } | Out-Null
        }

        if ($DryRun) {
            Write-AuditLog -Action '[L] Limpeza segura' -Result 'Simulado' -Details ("Estimado=" + (Format-Bytes -Bytes $chosenBytes))
        } else {
            Write-Ok 'Limpeza segura finalizada (arquivos em uso pelo sistema foram ignorados automaticamente).'
            Write-AuditLog -Action '[L] Limpeza segura' -Result 'Sucesso' -Details ("Estimado=" + (Format-Bytes -Bytes $chosenBytes))
        }
    } catch {
        Write-ErrMsg "Erro durante limpeza: $($_.Exception.Message)"
        Write-AuditLog -Action '[L] Limpeza segura' -Result 'Erro' -Details $_.Exception.Message
    }
}
