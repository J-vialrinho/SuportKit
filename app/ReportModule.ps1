<#
.SYNOPSIS
    ReportModule.ps1 - Geração de relatório HTML visual com abas/alertas e compactação ZIP para tickets.
#>

function HtmlEncode {
    param($Value)
    if ($null -eq $Value) { return '' }
    return [System.Net.WebUtility]::HtmlEncode([string]$Value)
}

function ConvertTo-HtmlTableRows {
    param(
        [array]$Items,
        [string[]]$Columns
    )
    if (-not $Items -or $Items.Count -eq 0) {
        return "<tr><td colspan='$($Columns.Count)' class='muted'>Nenhum registro encontrado.</td></tr>"
    }
    $sb = New-Object System.Text.StringBuilder
    foreach ($it in $Items) {
        $null = $sb.Append('<tr>')
        foreach ($col in $Columns) {
            $val = if ($it.PSObject.Properties[$col]) { $it.$col } else { '' }
            $null = $sb.Append("<td>$(HtmlEncode $val)</td>")
        }
        $null = $sb.AppendLine('</tr>')
    }
    return $sb.ToString()
}

function Export-TicketHtmlReport {
    param(
        [Parameter(Mandatory)]$Package,
        [Parameter(Mandatory)][string]$OutputPath
    )

    $sys      = $Package.Sistema
    $hw       = $Package.Hardware
    $drv      = $Package.DriversReboot
    $stopped  = @($Package.ServicosParados)
    $events   = @($Package.EventosCriticosErros)
    $nets     = @($Package.ConfiguracoesRede)
    $adapters = @($Package.AdaptadoresRede)
    $certs    = @($Package.CertificadosTLS)

    # Alertas coloridos
    $diskClass = if ($sys.DiscoC_LivrePct -lt 10) { 'bad' } elseif ($sys.DiscoC_LivrePct -lt 20) { 'warn' } else { 'ok' }
    $svcClass  = if ($stopped.Count -gt 3) { 'bad' } elseif ($stopped.Count -gt 0) { 'warn' } else { 'ok' }
    $evtClass  = if ($events.Count -ge 10) { 'bad' } elseif ($events.Count -gt 0) { 'warn' } else { 'ok' }

    $badDisks = if ($hw -and $hw.Discos) { @($hw.Discos | Where-Object { $_.StatusSaude -ne 'Healthy' }).Count } else { 0 }
    $hwClass  = if ($badDisks -gt 0) { 'bad' } else { 'ok' }

    $rebootPend = if ($drv) { [bool]$drv.ReinicializacaoPend } else { $false }
    $badDrvCnt  = if ($drv -and $drv.DispositivosComErro) { @($drv.DispositivosComErro).Count } else { 0 }
    $drvClass   = if ($badDrvCnt -gt 0 -or $rebootPend) { 'warn' } else { 'ok' }

    $expCerts = @($certs | Where-Object { $_.DiasRest -le 30 }).Count
    $certClass = if ($expCerts -gt 0) { 'warn' } else { 'ok' }

    $netRows     = ConvertTo-HtmlTableRows -Items $nets     -Columns @('Interface', 'Status', 'IPv4', 'Gateway', 'DNS')
    $adapterRows = ConvertTo-HtmlTableRows -Items $adapters -Columns @('Name', 'Status', 'MacAddress', 'LinkSpeed', 'InterfaceDescription')
    $svcRows     = ConvertTo-HtmlTableRows -Items $stopped  -Columns @('Name', 'DisplayName', 'Status', 'StartType')
    $evtRows     = ConvertTo-HtmlTableRows -Items $events   -Columns @('DataHora', 'Log', 'Nivel', 'ID', 'Origem', 'Mensagem')
    $diskRows    = if ($hw -and $hw.Discos) { ConvertTo-HtmlTableRows -Items $hw.Discos -Columns @('Nome', 'Tipo', 'TamanhoGB', 'StatusSaude', 'TemperaturaC', 'DesgastePct', 'ErrosLeitura', 'ErrosEscrita') } else { "<tr><td colspan='8' class='muted'>Sem dados de disco.</td></tr>" }
    $drvRows     = if ($drv -and $drv.DispositivosComErro) { ConvertTo-HtmlTableRows -Items $drv.DispositivosComErro -Columns @('FriendlyName', 'Class', 'Status', 'Problem') } else { "<tr><td colspan='4' class='muted'>Nenhum dispositivo com erro.</td></tr>" }
    $certRows    = ConvertTo-HtmlTableRows -Items $certs    -Columns @('Alvo', 'Emissor', 'NotAfter', 'DiasRest', 'ErrosTLS')

    $rebootHtml = if ($rebootPend) {
        "<span class='badge warn'>Reinicialização pendente</span> " + ((@($drv.MotivosRebootPendente) | ForEach-Object { HtmlEncode $_ }) -join ', ')
    } else {
        "<span class='badge ok'>Sem pendência de reinicialização</span>"
    }

    $html = @"
<!DOCTYPE html>
<html lang="pt-BR">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>SuporteKit - $(HtmlEncode $sys.Hostname)</title>
<style>
  :root { --bg:#0f172a; --card:#1e293b; --border:#334155; --text:#e2e8f0; --muted:#94a3b8; --accent:#38bdf8; --ok:#22c55e; --warn:#f59e0b; --bad:#ef4444; }
  * { box-sizing:border-box; }
  body { margin:0; font-family:Segoe UI, Arial, sans-serif; background:var(--bg); color:var(--text); padding:24px; }
  .wrap { max-width:1180px; margin:0 auto; }
  header { display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:12px; border-bottom:1px solid var(--border); padding-bottom:16px; margin-bottom:20px; }
  h1 { margin:0; font-size:24px; color:var(--accent); letter-spacing:1px; }
  .meta { color:var(--muted); font-size:13px; }
  .cards { display:grid; grid-template-columns:repeat(auto-fit, minmax(175px, 1fr)); gap:12px; margin-bottom:20px; }
  .card { background:var(--card); border:1px solid var(--border); border-radius:10px; padding:14px; border-left:4px solid var(--accent); }
  .card.ok { border-left-color:var(--ok); }
  .card.warn { border-left-color:var(--warn); }
  .card.bad { border-left-color:var(--bad); }
  .card .label { font-size:12px; color:var(--muted); text-transform:uppercase; }
  .card .val { font-size:22px; font-weight:600; margin-top:4px; }
  .tabs { display:flex; flex-wrap:wrap; gap:6px; margin-bottom:12px; }
  .tab { background:var(--card); border:1px solid var(--border); color:var(--text); padding:8px 14px; border-radius:6px; cursor:pointer; font-size:13px; }
  .tab.active { background:var(--accent); color:#0b1220; border-color:var(--accent); font-weight:600; }
  .panel { display:none; background:var(--card); border:1px solid var(--border); border-radius:10px; padding:16px; overflow-x:auto; }
  .panel.active { display:block; }
  table { width:100%; border-collapse:collapse; font-size:13px; margin-top:8px; }
  th, td { text-align:left; padding:8px 10px; border-bottom:1px solid var(--border); vertical-align:top; }
  th { color:var(--accent); font-weight:600; white-space:nowrap; }
  .muted { color:var(--muted); }
  .badge { display:inline-block; padding:3px 8px; border-radius:99px; font-size:12px; font-weight:600; }
  .badge.ok { background:rgba(34,197,94,.2); color:#4ade80; }
  .badge.warn { background:rgba(245,158,11,.2); color:#fbbf24; }
  .kv { display:grid; grid-template-columns:200px 1fr; gap:6px 12px; font-size:14px; }
  .kv div:nth-child(odd) { color:var(--muted); }
  h3 { margin:14px 0 6px; color:var(--accent); font-size:15px; }
</style>
</head>
<body>
<div class="wrap">
  <header>
    <div>
      <h1>SUPORTEKIT • Relatório de Chamado</h1>
      <div class="meta">Gerado em $(HtmlEncode $Package.GeradoEm) • Host: <b>$(HtmlEncode $sys.Hostname)</b> • Usuário: $(HtmlEncode $sys.Usuario) • v$(HtmlEncode $Package.VersaoSuporteKit)</div>
    </div>
    <div>$rebootHtml</div>
  </header>

  <section class="cards">
    <div class="card $diskClass"><div class="label">Disco C: Livre</div><div class="val">$($sys.DiscoC_LivrePct)%</div><div class="meta">$($sys.DiscoC_LivreGB) GB de $($sys.DiscoC_TotalGB) GB</div></div>
    <div class="card $hwClass"><div class="label">Saúde Discos</div><div class="val">$badDisks alerta(s)</div><div class="meta">Total: $(if ($hw -and $hw.Discos) { @($hw.Discos).Count } else { 0 }) disco(s)</div></div>
    <div class="card $svcClass"><div class="label">Serviços Parados</div><div class="val">$($stopped.Count)</div><div class="meta">Relevantes / Automáticos</div></div>
    <div class="card $evtClass"><div class="label">Erros Event Viewer</div><div class="val">$($events.Count)</div><div class="meta">System / Application</div></div>
    <div class="card $drvClass"><div class="label">Drivers com Erro</div><div class="val">$badDrvCnt</div><div class="meta">Reboot pendente: $(if ($rebootPend) {'Sim'} else {'Não'})</div></div>
    <div class="card $certClass"><div class="label">Cert. TLS ≤ 30d</div><div class="val">$expCerts</div><div class="meta">Inspecionados: $($certs.Count)</div></div>
  </section>

  <div class="tabs">
    <button class="tab active" onclick="showTab('resumo', this)">Resumo</button>
    <button class="tab" onclick="showTab('rede', this)">Rede</button>
    <button class="tab" onclick="showTab('servicos', this)">Serviços ($($stopped.Count))</button>
    <button class="tab" onclick="showTab('eventos', this)">Event Viewer ($($events.Count))</button>
    <button class="tab" onclick="showTab('hardware', this)">Hardware &amp; Drivers</button>
    <button class="tab" onclick="showTab('tls', this)">Certificados TLS ($($certs.Count))</button>
  </div>

  <div id="resumo" class="panel active">
    <h3>Informações do Sistema</h3>
    <div class="kv">
      <div>Hostname</div><div>$(HtmlEncode $sys.Hostname)</div>
      <div>Usuário</div><div>$(HtmlEncode $sys.Usuario)</div>
      <div>Windows</div><div>$(HtmlEncode $sys.Windows) $(HtmlEncode $sys.VersaoDisplay) (Build $(HtmlEncode $sys.Build), $(HtmlEncode $sys.Arquitetura))</div>
      <div>Fabricante / Modelo</div><div>$(HtmlEncode $sys.Fabricante) $(HtmlEncode $sys.Modelo)</div>
      <div>Serial (BIOS)</div><div>$(HtmlEncode $sys.SerialBIOS)</div>
      <div>Último Boot / Uptime</div><div>$(HtmlEncode $sys.UltimoBoot) • $(HtmlEncode $sys.Uptime)</div>
      <div>Disco C:</div><div>$($sys.DiscoC_LivreGB) GB livres de $($sys.DiscoC_TotalGB) GB ($($sys.DiscoC_LivrePct)%)</div>
      <div>Reinicialização</div><div>$rebootHtml</div>
    </div>
  </div>

  <div id="rede" class="panel">
    <h3>Configurações IP / Gateway / DNS</h3>
    <table><thead><tr><th>Interface</th><th>Status</th><th>IPv4</th><th>Gateway</th><th>DNS</th></tr></thead><tbody>$netRows</tbody></table>
    <h3>Adaptadores de Rede</h3>
    <table><thead><tr><th>Nome</th><th>Status</th><th>MAC</th><th>Velocidade</th><th>Descrição</th></tr></thead><tbody>$adapterRows</tbody></table>
  </div>

  <div id="servicos" class="panel">
    <h3>Serviços Parados Relevantes</h3>
    <table><thead><tr><th>Serviço</th><th>Nome Exibição</th><th>Status</th><th>Inicialização</th></tr></thead><tbody>$svcRows</tbody></table>
  </div>

  <div id="eventos" class="panel">
    <h3>Últimos Erros Críticos e Erros (System / Application)</h3>
    <table><thead><tr><th>Data/Hora</th><th>Log</th><th>Nível</th><th>ID</th><th>Origem</th><th>Mensagem</th></tr></thead><tbody>$evtRows</tbody></table>
  </div>

  <div id="hardware" class="panel">
    <h3>Discos Físicos / SMART</h3>
    <table><thead><tr><th>Nome</th><th>Tipo</th><th>GB</th><th>Saúde</th><th>Temp °C</th><th>Desgaste</th><th>Erros Leit.</th><th>Erros Escr.</th></tr></thead><tbody>$diskRows</tbody></table>
    <h3>Dispositivos com Problema</h3>
    <table><thead><tr><th>Dispositivo</th><th>Classe</th><th>Status</th><th>Problema</th></tr></thead><tbody>$drvRows</tbody></table>
  </div>

  <div id="tls" class="panel">
    <h3>Certificados TLS Inspecionados na Sessão</h3>
    <table><thead><tr><th>Alvo</th><th>Emissor</th><th>Expira em</th><th>Dias Rest.</th><th>Validação TLS</th></tr></thead><tbody>$certRows</tbody></table>
  </div>
</div>
<script>
function showTab(id, btn) {
  document.querySelectorAll('.panel').forEach(p => p.classList.remove('active'));
  document.querySelectorAll('.tab').forEach(t => t.classList.remove('active'));
  document.getElementById(id).classList.add('active');
  btn.classList.add('active');
}
</script>
</body>
</html>
"@

    $html | Set-Content -LiteralPath $OutputPath -Encoding UTF8
}

function Compress-TicketPackage {
    param(
        [Parameter(Mandatory)][string[]]$Files,
        [Parameter(Mandatory)][string]$ZipPath,
        [string]$SessionLogPath = ''
    )
    $existing = @($Files | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    if ($SessionLogPath -and (Test-Path -LiteralPath $SessionLogPath)) {
        $existing += $SessionLogPath
    }
    if ($existing.Count -eq 0) {
        Write-WarnMsg 'Nenhum arquivo disponível para compactação.'
        return $false
    }
    Compress-Archive -LiteralPath $existing -DestinationPath $ZipPath -Force -ErrorAction Stop
    return $true
}
