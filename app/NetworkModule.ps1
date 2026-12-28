<#
.SYNOPSIS
    NetworkModule.ps1 - Módulo de Rede Avançada para o SuporteKit.

.DESCRIPTION
    Fornece diagnóstico avançado de rotas, traceroute, teste de portas TCP com latência,
    consulta/comparação DNS (local vs externo), descoberta de Path MTU (DF),
    inventário de adaptadores/VPN/proxy/conexões, inspeção TLS e captura nativa (netsh trace).
    Reutiliza helpers do SuporteKit.ps1 (Write-Section, Write-AuditLog, Invoke-PlannedStep, etc.).
#>

# Buffer em memória com os resultados coletados durante a sessão de Rede Avançada
$Script:NetAdvHistory = New-Object System.Collections.Generic.List[object]

function Add-NetAdvRecord {
    param(
        [Parameter(Mandatory)][string]$Category,
        [Parameter(Mandatory)]$Data,
        [Parameter(Mandatory)][string]$SummaryText
    )
    $Script:NetAdvHistory.Add([PSCustomObject]@{
        DataHora  = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Categoria = $Category
        Resumo    = $SummaryText
        Dados     = $Data
    }) | Out-Null
}

# ==============================================================================
# 1. Rotas, Traceroute e Portas TCP
# ==============================================================================
function Invoke-NetAdvRoutes {
    Write-Section 'Rede Avançada > Rotas e Conectividade'
    Write-Host '  [1] Exibir tabela de rotas ativas e gateway padrão (com métrica)'
    Write-Host '  [2] Executar traceroute (tracert) com limite de hops e timeout'
    Write-Host '  [3] Testar portas TCP com medição de latência'
    Write-Host '  [0] Voltar'
    $sub = (Read-Host 'Escolha uma opção').Trim()

    switch ($sub) {
        '1' {
            if ($DryRun) {
                Write-DryMsg 'Consultaria rotas IPv4 ativas e métricas de interface (Get-NetRoute + Get-NetIPInterface).'
                Write-AuditLog -Action '[9.1.1] Tabela de rotas' -Result 'Simulado' -Details 'Modo DryRun'
                return
            }
            try {
                $ifMetrics = @{}
                Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object {
                    $ifMetrics[$_.InterfaceIndex] = $_.InterfaceMetric
                }

                $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop |
                    Where-Object { $_.NextHop -ne '0.0.0.0' -or $_.DestinationPrefix -eq '0.0.0.0/0' } |
                    Sort-Object RouteMetric, DestinationPrefix |
                    ForEach-Object {
                        [PSCustomObject]@{
                            Destino          = $_.DestinationPrefix
                            NextHop          = $_.NextHop
                            Interface        = $_.InterfaceAlias
                            MetricaRota      = $_.RouteMetric
                            MetricaInterface = if ($ifMetrics.ContainsKey($_.InterfaceIndex)) { $ifMetrics[$_.InterfaceIndex] } else { 'N/A' }
                            MetricaTotal     = if ($ifMetrics.ContainsKey($_.InterfaceIndex)) { [int]$_.RouteMetric + [int]$ifMetrics[$_.InterfaceIndex] } else { $_.RouteMetric }
                        }
                    })

                $defaults = @($routes | Where-Object { $_.Destino -eq '0.0.0.0/0' })
                Write-Host "`n--- Gateway(s) Padrão (0.0.0.0/0) ---" -ForegroundColor White
                if ($defaults) {
                    $defaults | Format-Table Destino, NextHop, Interface, MetricaRota, MetricaInterface, MetricaTotal -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
                } else {
                    Write-WarnMsg 'Nenhum gateway padrão IPv4 encontrado.'
                }

                Write-Host '--- Tabela de Rotas Ativas (até 30 entradas com NextHop) ---' -ForegroundColor White
                $routes | Select-Object -First 30 | Format-Table Destino, NextHop, Interface, MetricaRota, MetricaInterface -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

                Add-NetAdvRecord -Category 'Rotas' -Data @($routes) -SummaryText ("Rotas=$($routes.Count) | Gateways=$($defaults.Count)")
                Write-AuditLog -Action '[9.1.1] Tabela de rotas' -Result 'Sucesso' -Details "Rotas=$($routes.Count)"
            } catch {
                Write-ErrMsg "Falha ao consultar rotas: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.1.1] Tabela de rotas' -Result 'Erro' -Details $_.Exception.Message
            }
        }
        '2' {
            $target = (Read-Host 'Informe o host ou IP para traceroute (ex.: 1.1.1.1)').Trim()
            if ([string]::IsNullOrWhiteSpace($target)) { Write-WarnMsg 'Host não informado.'; return }
            $hopsIn = (Read-Host 'Máximo de hops [padrão: 15]').Trim()
            $timeoutIn = (Read-Host 'Timeout por hop em ms [padrão: 1000]').Trim()
            $maxHops = if ($hopsIn -match '^\d+$' -and [int]$hopsIn -gt 0) { [int]$hopsIn } else { 15 }
            $timeoutMs = if ($timeoutIn -match '^\d+$' -and [int]$timeoutIn -ge 100) { [int]$timeoutIn } else { 1000 }

            try {
                $out = Invoke-PlannedStep -Description "Executando tracert para $target (hops=$maxHops, timeout=${timeoutMs}ms)..." `
                    -CommandDisplay "tracert -d -h $maxHops -w $timeoutMs $target" `
                    -ScriptBlock {
                        $lines = & tracert.exe -d -h $maxHops -w $timeoutMs $target 2>&1
                        $lines | ForEach-Object { Write-Host $_ }
                        return ($lines -join "`n")
                    }
                if ($DryRun) {
                    Write-AuditLog -Action '[9.1.2] Traceroute' -Result 'Simulado' -Details "$target (h=$maxHops, w=$timeoutMs)"
                } else {
                    Add-NetAdvRecord -Category 'Traceroute' -Data @{ Alvo = $target; MaxHops = $maxHops; TimeoutMs = $timeoutMs; Saida = $out } -SummaryText "tracert $target (h=$maxHops)"
                    Write-AuditLog -Action '[9.1.2] Traceroute' -Result 'Sucesso' -Details "Alvo=$target"
                }
            } catch {
                Write-ErrMsg "Falha no traceroute: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.1.2] Traceroute' -Result 'Erro' -Details $_.Exception.Message
            }
        }
        '3' {
            $target = (Read-Host 'Informe o host ou IP (ex.: 1.1.1.1 ou google.com)').Trim()
            if ([string]::IsNullOrWhiteSpace($target)) { Write-WarnMsg 'Host não informado.'; return }
            $portsIn = (Read-Host 'Portas TCP separadas por vírgula [padrão: 443,3389,445,53,80]').Trim()
            if ([string]::IsNullOrWhiteSpace($portsIn)) { $portsIn = '443,3389,445,53,80' }
            $ports = $portsIn -split '[,;\s]+' | Where-Object { $_ -match '^\d+$' } | ForEach-Object { [int]$_ } | Where-Object { $_ -ge 1 -and $_ -le 65535 } | Select-Object -Unique

            if (-not $ports) { Write-WarnMsg 'Nenhuma porta válida informada.'; return }

            if ($DryRun) {
                Write-DryMsg "Testaria conexão TCP com latência para $target nas portas: $($ports -join ', ')."
                Write-AuditLog -Action '[9.1.3] Teste de portas TCP' -Result 'Simulado' -Details "$target [$($ports -join ',')]"
                return
            }

            try {
                $results = foreach ($port in $ports) {
                    $sw = [System.Diagnostics.Stopwatch]::StartNew()
                    $status = 'FECHADA/TIMEOUT'
                    $client = $null
                    try {
                        $client = New-Object System.Net.Sockets.TcpClient
                        $async = $client.BeginConnect($target, $port, $null, $null)
                        if ($async.AsyncWaitHandle.WaitOne(2500, $false)) {
                            $client.EndConnect($async)
                            $status = 'ABERTA'
                        }
                    } catch {
                        $status = 'RECUSADA/ERRO'
                    } finally {
                        $sw.Stop()
                        if ($client) { $client.Close() }
                    }
                    [PSCustomObject]@{
                        Destino   = $target
                        Porta     = $port
                        Status    = $status
                        LatenciaMs= [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
                    }
                }
                $results | Format-Table Destino, Porta, Status, LatenciaMs -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
                Add-NetAdvRecord -Category 'PortasTCP' -Data @($results) -SummaryText ("Alvo=$target | Portas=" + ($ports -join ','))
                Write-AuditLog -Action '[9.1.3] Teste de portas TCP' -Result 'Sucesso' -Details "$target [$($ports -join ',')]"
            } catch {
                Write-ErrMsg "Falha ao testar portas TCP: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.1.3] Teste de portas TCP' -Result 'Erro' -Details $_.Exception.Message
            }
        }
    }
}

# ==============================================================================
# 2. DNS e Resolução (A, AAAA, CNAME, MX, NS, PTR + comparativo local vs externo)
# ==============================================================================
function Get-DnsAnswersString {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Type,
        [string]$Server = ''
    )
    try {
        $params = @{ Name = $Name; Type = $Type; ErrorAction = 'Stop' }
        if ($Server) { $params['Server'] = $Server }
        $res = Resolve-DnsName @params
        $vals = switch ($Type) {
            'A'     { $res | Where-Object { $_.Type -eq 'A' }     | ForEach-Object { $_.IPAddress } }
            'AAAA'  { $res | Where-Object { $_.Type -eq 'AAAA' }  | ForEach-Object { $_.IPAddress } }
            'CNAME' { $res | Where-Object { $_.Type -eq 'CNAME' } | ForEach-Object { $_.NameHost } }
            'MX'    { $res | Where-Object { $_.Type -eq 'MX' }    | ForEach-Object { "$($_.Preference) $($_.NameExchange)" } }
            'NS'    { $res | Where-Object { $_.Type -eq 'NS' }    | ForEach-Object { $_.NameHost } }
            'PTR'   { $res | Where-Object { $_.Type -eq 'PTR' }   | ForEach-Object { $_.NameHost } }
        }
        $joined = ($vals | Sort-Object -Unique) -join '; '
        if ([string]::IsNullOrWhiteSpace($joined)) { return '(sem registro)' }
        return $joined
    } catch {
        return "ERRO: $($_.Exception.Message)"
    }
}

function Invoke-NetAdvDns {
    Write-Section 'Rede Avançada > DNS e Resolução'
    Write-Host '  [1] Consultar registros A, AAAA, CNAME, MX, NS e PTR'
    Write-Host '  [2] Comparar DNS da interface vs resolver externo (1.1.1.1 / 8.8.8.8)'
    Write-Host '  [0] Voltar'
    $sub = (Read-Host 'Escolha uma opção').Trim()

    switch ($sub) {
        '1' {
            $domain = (Read-Host 'Informe o domínio (ou IP para PTR, ex.: google.com)').Trim()
            if ([string]::IsNullOrWhiteSpace($domain)) { Write-WarnMsg 'Domínio/IP não informado.'; return }
            $server = (Read-Host 'Servidor DNS específico (opcional, ENTER para padrão)').Trim()

            if ($DryRun) {
                $srvTxt = if ($server) { " -Server $server" } else { '' }
                Write-DryMsg "Consultaria Resolve-DnsName para $domain nos tipos A, AAAA, CNAME, MX, NS e PTR$srvTxt."
                Write-AuditLog -Action '[9.2.1] Consulta DNS completa' -Result 'Simulado' -Details $domain
                return
            }

            try {
                $isIp = ($domain -as [ipaddress]) -ne $null
                $types = if ($isIp) { @('PTR') } else { @('A', 'AAAA', 'CNAME', 'MX', 'NS') }
                $rows = foreach ($t in $types) {
                    [PSCustomObject]@{
                        Tipo     = $t
                        Consulta = $domain
                        Servidor = if ($server) { $server } else { 'Padrão' }
                        Resposta = Get-DnsAnswersString -Name $domain -Type $t -Server $server
                    }
                }
                if (-not $isIp) {
                    $ptrIp = Resolve-DnsName -Name $domain -Type A -ErrorAction SilentlyContinue | Where-Object { $_.Type -eq 'A' } | Select-Object -First 1 -ExpandProperty IPAddress
                    if ($ptrIp) {
                        $rows += [PSCustomObject]@{
                            Tipo     = 'PTR'
                            Consulta = $ptrIp
                            Servidor = if ($server) { $server } else { 'Padrão' }
                            Resposta = Get-DnsAnswersString -Name $ptrIp -Type 'PTR' -Server $server
                        }
                    }
                }
                $rows | Format-Table Tipo, Consulta, Servidor, Resposta -Wrap | Out-String | ForEach-Object { Write-Host $_ }
                Add-NetAdvRecord -Category 'DNS_Registros' -Data @($rows) -SummaryText "Consulta DNS: $domain"
                Write-AuditLog -Action '[9.2.1] Consulta DNS completa' -Result 'Sucesso' -Details $domain
            } catch {
                Write-ErrMsg "Falha na consulta DNS: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.2.1] Consulta DNS completa' -Result 'Erro' -Details $_.Exception.Message
            }
        }
        '2' {
            $domain = (Read-Host 'Informe o domínio para comparar (ex.: google.com)').Trim()
            if ([string]::IsNullOrWhiteSpace($domain)) { Write-WarnMsg 'Domínio não informado.'; return }
            $extDns = (Read-Host 'Resolver externo [padrão: 1.1.1.1,8.8.8.8]').Trim()
            if ([string]::IsNullOrWhiteSpace($extDns)) { $extDns = '1.1.1.1,8.8.8.8' }
            $extServers = $extDns -split '[,;\s]+' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } | Select-Object -Unique

            if ($DryRun) {
                Write-DryMsg "Compararia resposta DNS A de $domain no DNS configurado da interface contra: $($extServers -join ', ')."
                Write-AuditLog -Action '[9.2.2] Comparação DNS' -Result 'Simulado' -Details $domain
                return
            }

            try {
                $localDnsList = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                    Where-Object { $_.ServerAddresses } |
                    ForEach-Object { $_.ServerAddresses } |
                    Select-Object -Unique

                $serversToTest = @()
                if ($localDnsList) {
                    foreach ($ls in $localDnsList) {
                        $serversToTest += [PSCustomObject]@{ Origem = 'Interface Local'; Servidor = $ls }
                    }
                } else {
                    $serversToTest += [PSCustomObject]@{ Origem = 'Padrão do SO'; Servidor = '' }
                }
                foreach ($es in $extServers) {
                    $serversToTest += [PSCustomObject]@{ Origem = 'Externo'; Servidor = $es }
                }

                $rows = foreach ($st in $serversToTest) {
                    $ans = Get-DnsAnswersString -Name $domain -Type 'A' -Server $st.Servidor
                    [PSCustomObject]@{
                        Origem   = $st.Origem
                        Servidor = if ($st.Servidor) { $st.Servidor } else { 'Padrão' }
                        Resposta = $ans
                    }
                }
                $rows | Format-Table Origem, Servidor, Resposta -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

                $uniqueAnswers = @($rows | Where-Object { $_.Resposta -notlike 'ERRO:*' } | Select-Object -ExpandProperty Resposta -Unique)
                if ($uniqueAnswers.Count -gt 1) {
                    Write-WarnMsg 'Divergência detectada entre resolvers! Pode indicar split-DNS, bloqueio ou cache desatualizado.'
                } elseif ($uniqueAnswers.Count -eq 1) {
                    Write-Ok 'Todos os resolvers que responderam retornaram o mesmo resultado.'
                }

                Add-NetAdvRecord -Category 'DNS_Comparacao' -Data @($rows) -SummaryText "Comparação DNS: $domain"
                Write-AuditLog -Action '[9.2.2] Comparação DNS' -Result 'Sucesso' -Details $domain
            } catch {
                Write-ErrMsg "Falha na comparação DNS: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.2.2] Comparação DNS' -Result 'Erro' -Details $_.Exception.Message
            }
        }
    }
}

# ==============================================================================
# 3. Path MTU e fragmentação (ping -f -l)
# ==============================================================================
function Invoke-NetAdvMtu {
    Write-Section 'Rede Avançada > Descoberta de Path MTU (DF)'
    $target = (Read-Host 'Informe o host ou IP [padrão: 1.1.1.1]').Trim()
    if ([string]::IsNullOrWhiteSpace($target)) { $target = '1.1.1.1' }
    $minIn = (Read-Host 'Payload mínimo em bytes [padrão: 1200]').Trim()
    $maxIn = (Read-Host 'Payload máximo em bytes [padrão: 1472]').Trim()
    $low  = if ($minIn -match '^\d+$' -and [int]$minIn -ge 68) { [int]$minIn } else { 1200 }
    $high = if ($maxIn -match '^\d+$' -and [int]$maxIn -le 9000 -and [int]$maxIn -ge $low) { [int]$maxIn } else { 1472 }

    if ($DryRun) {
        Write-DryMsg "Executaria busca binária de Path MTU com 'ping -n 1 -f -l <payload> $target' entre $low e $high bytes."
        Write-AuditLog -Action '[9.3] Descoberta Path MTU' -Result 'Simulado' -Details "$target ($low..$high)"
        return
    }

    try {
        Write-Info "Testando Path MTU para $target (payload $low..$high bytes, bit DF ativo)..."
        $bestPayload = $null
        while ($low -le $high) {
            $mid = [math]::Floor(($low + $high) / 2)
            $out = (& ping.exe -n 1 -w 1200 -f -l $mid $target 2>&1) -join ' '
            $ok = ($LASTEXITCODE -eq 0) -and ($out -notmatch 'fragment|fragmentad|100%')
            if ($ok) {
                Write-Host "  Payload $mid bytes (MTU $($mid + 28)): OK" -ForegroundColor Green
                $bestPayload = $mid
                $low = $mid + 1
            } else {
                Write-Host "  Payload $mid bytes (MTU $($mid + 28)): FRAGMENTA/BLOQUEADO" -ForegroundColor Yellow
                $high = $mid - 1
            }
        }

        if ($null -ne $bestPayload) {
            $idealMtu = $bestPayload + 28
            Write-Ok "Maior payload sem fragmentação: $bestPayload bytes | Path MTU ideal: $idealMtu bytes"
            $res = [PSCustomObject]@{ Alvo = $target; PayloadIdeal = $bestPayload; MtuIdeal = $idealMtu }
            Add-NetAdvRecord -Category 'PathMTU' -Data $res -SummaryText "MTU $target = $idealMtu (payload $bestPayload)"
            Write-AuditLog -Action '[9.3] Descoberta Path MTU' -Result 'Sucesso' -Details "Alvo=$target MTU=$idealMtu"
        } else {
            Write-WarnMsg "Não foi possível determinar o MTU nessa faixa (ICMP pode estar bloqueado ou limite abaixo do mínimo)."
            Write-AuditLog -Action '[9.3] Descoberta Path MTU' -Result 'Aviso' -Details "Alvo=$target sem resposta DF"
        }
    } catch {
        Write-ErrMsg "Falha na descoberta de MTU: $($_.Exception.Message)"
        Write-AuditLog -Action '[9.3] Descoberta Path MTU' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# 4. Adaptadores (físicos/virtuais/VPN), Proxy (WinHTTP/WinINET/env) e Conexões
# ==============================================================================
function Invoke-NetAdvAdaptersProxy {
    Write-Section 'Rede Avançada > Adaptadores, VPN, Proxy e Conexões'
    Write-Host '  [1] Listar adaptadores físicos, virtuais e VPN (status, MAC, IP, link, driver)'
    Write-Host '  [2] Exibir estado de Proxy (WinHTTP, WinINET/PAC/WPAD, variáveis de ambiente)'
    Write-Host '  [3] Listar conexões TCP ativas (LISTEN / ESTABLISHED) com processo e PID'
    Write-Host '  [0] Voltar'
    $sub = (Read-Host 'Escolha uma opção').Trim()

    switch ($sub) {
        '1' {
            if ($DryRun) {
                Write-DryMsg 'Listaria adaptadores físicos, virtuais e VPN via Get-NetAdapter e Get-NetIPAddress (com driver).'
                Write-AuditLog -Action '[9.4.1] Adaptadores e VPN' -Result 'Simulado' -Details 'Modo DryRun'
                return
            }
            try {
                $adapters = Get-NetAdapter -IncludeHidden -ErrorAction Stop |
                    Where-Object { $_.InterfaceDescription -and $_.Name -notmatch '^Microsoft Kernel Debug|^Teredo|^6to4|^IP-HTTPS' } |
                    Sort-Object @{ Expression = { $_.Status -eq 'Up' }; Descending = $true }, Name

                $rows = @(foreach ($a in $adapters) {
                    $ips = (Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
                        ForEach-Object { $_.IPAddress }) -join ', '
                    $tipo = if ($a.InterfaceDescription -match 'VPN|TAP|TUN|WireGuard|AnyConnect|Fortinet|SonicWall|OpenVPN|ZeroTier|Tailscale|GlobalProtect|PPP') {
                        'VPN'
                    } elseif ($a.HardwareInterface) {
                        'Físico'
                    } else {
                        'Virtual'
                    }
                    [PSCustomObject]@{
                        Nome       = $a.Name
                        Tipo       = $tipo
                        Status     = $a.Status
                        MAC        = $a.MacAddress
                        IPv4       = if ($ips) { $ips } else { 'N/A' }
                        Link       = $a.LinkSpeed
                        Driver     = "$($a.DriverDescription) ($($a.DriverVersion))"
                    }
                })
                $rows | Format-Table Nome, Tipo, Status, MAC, IPv4, Link -AutoSize | Out-String | ForEach-Object { Write-Host $_ }
                Write-Host '--- Drivers ---' -ForegroundColor White
                $rows | Format-Table Nome, Tipo, Driver -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

                Add-NetAdvRecord -Category 'Adaptadores' -Data @($rows) -SummaryText "Adaptadores=$($rows.Count)"
                Write-AuditLog -Action '[9.4.1] Adaptadores e VPN' -Result 'Sucesso' -Details "Total=$($rows.Count)"
            } catch {
                Write-ErrMsg "Falha ao listar adaptadores: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.4.1] Adaptadores e VPN' -Result 'Erro' -Details $_.Exception.Message
            }
        }
        '2' {
            if ($DryRun) {
                Write-DryMsg 'Consultaria WinHTTP (netsh winhttp show proxy), WinINET/PAC/WPAD no Registro e variáveis HTTP_PROXY/HTTPS_PROXY.'
                Write-AuditLog -Action '[9.4.2] Estado de Proxy' -Result 'Simulado' -Details 'Modo DryRun'
                return
            }
            try {
                Write-Host "`n--- WinHTTP Proxy ---" -ForegroundColor White
                $winhttp = (& netsh.exe winhttp show proxy 2>&1) -join "`n"
                Write-Host $winhttp

                Write-Host "`n--- WinINET / IE / Sistema (HKCU) ---" -ForegroundColor White
                $inetPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
                $inet = Get-ItemProperty -LiteralPath $inetPath -ErrorAction SilentlyContinue
                $wininetInfo = [PSCustomObject]@{
                    ProxyEnable   = if ($inet.PSObject.Properties['ProxyEnable'])   { [bool]$inet.ProxyEnable } else { $false }
                    ProxyServer   = if ($inet.PSObject.Properties['ProxyServer'])   { $inet.ProxyServer }       else { '(não definido)' }
                    ProxyOverride = if ($inet.PSObject.Properties['ProxyOverride']) { $inet.ProxyOverride }     else { '(não definido)' }
                    PAC_AutoConfig= if ($inet.PSObject.Properties['AutoConfigURL']) { $inet.AutoConfigURL }     else { '(não definido)' }
                    WPAD_AutoDetect= if ($inet.PSObject.Properties['AutoDetect'])   { [bool]$inet.AutoDetect }  else { $false }
                }
                $wininetInfo | Format-List | Out-String | ForEach-Object { Write-Host $_ }

                Write-Host '--- Variáveis de Ambiente ---' -ForegroundColor White
                $envNames = @('HTTP_PROXY', 'HTTPS_PROXY', 'NO_PROXY', 'ALL_PROXY')
                $envRows = foreach ($n in $envNames) {
                    [PSCustomObject]@{
                        Variavel = $n
                        Processo = [Environment]::GetEnvironmentVariable($n, 'Process')
                        Usuario  = [Environment]::GetEnvironmentVariable($n, 'User')
                        Maquina  = [Environment]::GetEnvironmentVariable($n, 'Machine')
                    }
                }
                $envRows | Format-Table Variavel, Processo, Usuario, Maquina -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

                $data = @{ WinHTTP = $winhttp; WinINET = $wininetInfo; Env = @($envRows) }
                Add-NetAdvRecord -Category 'Proxy' -Data $data -SummaryText "ProxyEnable=$($wininetInfo.ProxyEnable) | PAC=$($wininetInfo.PAC_AutoConfig)"
                Write-AuditLog -Action '[9.4.2] Estado de Proxy' -Result 'Sucesso' -Details "ProxyEnable=$($wininetInfo.ProxyEnable)"
            } catch {
                Write-ErrMsg "Falha ao consultar proxy: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.4.2] Estado de Proxy' -Result 'Erro' -Details $_.Exception.Message
            }
        }
        '3' {
            if ($DryRun) {
                Write-DryMsg 'Consultaria conexões TCP em estado Listen/Established via Get-NetTCPConnection mapeando PID para nome do processo.'
                Write-AuditLog -Action '[9.4.3] Conexões TCP ativas' -Result 'Simulado' -Details 'Modo DryRun'
                return
            }
            try {
                $procs = @{}
                Get-Process -ErrorAction SilentlyContinue | ForEach-Object { $procs[$_.Id] = $_.ProcessName }

                $conns = @(Get-NetTCPConnection -State Listen, Established -ErrorAction Stop |
                    Where-Object { $_.LocalAddress -ne '::1' -and $_.LocalAddress -ne '127.0.0.1' -or $_.State -eq 'Listen' } |
                    Sort-Object State, LocalPort |
                    ForEach-Object {
                        [PSCustomObject]@{
                            Estado        = $_.State
                            Local         = "$($_.LocalAddress):$($_.LocalPort)"
                            Remoto        = "$($_.RemoteAddress):$($_.RemotePort)"
                            PID           = $_.OwningProcess
                            Processo      = if ($procs.ContainsKey($_.OwningProcess)) { $procs[$_.OwningProcess] } else { 'N/A' }
                        }
                    })

                Write-Host "`n--- Conexões TCP (total: $($conns.Count) | exibindo até 40) ---" -ForegroundColor White
                $conns | Select-Object -First 40 | Format-Table Estado, Local, Remoto, PID, Processo -AutoSize | Out-String | ForEach-Object { Write-Host $_ }

                Add-NetAdvRecord -Category 'ConexoesTCP' -Data @($conns | Select-Object -First 100) -SummaryText "Conexões=$($conns.Count)"
                Write-AuditLog -Action '[9.4.3] Conexões TCP ativas' -Result 'Sucesso' -Details "Total=$($conns.Count)"
            } catch {
                Write-ErrMsg "Falha ao listar conexões TCP: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.4.3] Conexões TCP ativas' -Result 'Erro' -Details $_.Exception.Message
            }
        }
    }
}

# ==============================================================================
# 5. Certificados TLS e Captura de Pacotes (netsh trace)
# ==============================================================================
function Invoke-NetAdvTlsAndCapture {
    Write-Section 'Rede Avançada > Certificados TLS e Captura'
    Write-Host '  [1] Inspecionar certificado TLS (cadeia, emissor, SAN, expiração)'
    Write-Host '  [2] Iniciar captura de pacotes nativa (netsh trace)'
    Write-Host '  [3] Parar captura de pacotes nativa (netsh trace stop)'
    Write-Host '  [0] Voltar'
    $sub = (Read-Host 'Escolha uma opção').Trim()

    switch ($sub) {
        '1' {
            $hp = (Read-Host 'Informe host:porta (ex.: google.com:443)').Trim()
            if ([string]::IsNullOrWhiteSpace($hp)) { Write-WarnMsg 'Host não informado.'; return }
            $parts = $hp -split ':'
            $hostName = $parts[0]
            $port = if ($parts.Count -ge 2 -and $parts[1] -match '^\d+$') { [int]$parts[1] } else { 443 }

            if ($DryRun) {
                Write-DryMsg "Abriria conexão TLS em ${hostName}:${port} para inspecionar cadeia, emissor, SAN e expiração."
                Write-AuditLog -Action '[9.5.1] Inspeção TLS' -Result 'Simulado' -Details "${hostName}:${port}"
                return
            }

            $tcp = $null
            $ssl = $null
            try {
                Write-Info "Conectando via TLS em ${hostName}:${port}..."
                $tcp = New-Object System.Net.Sockets.TcpClient
                $async = $tcp.BeginConnect($hostName, $port, $null, $null)
                if (-not $async.AsyncWaitHandle.WaitOne(5000, $false)) {
                    throw "Timeout ao conectar em ${hostName}:${port}."
                }
                $tcp.EndConnect($async)

                $script:LastTlsPolicyErrors = $null
                $callback = {
                    param($sender, $cert, $chain, $sslPolicyErrors)
                    $script:LastTlsPolicyErrors = $sslPolicyErrors
                    return $true
                }
                $ssl = New-Object System.Net.Security.SslStream($tcp.GetStream(), $false, $callback)
                $ssl.AuthenticateAsClient($hostName)

                $leaf = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
                $chainObj = New-Object System.Security.Cryptography.X509Certificates.X509Chain
                $chainOk = $chainObj.Build($leaf)

                $sanExt = $leaf.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.17' }
                $sanText = if ($sanExt) { ($sanExt.Format($false)) } else { '(sem SAN)' }
                $daysLeft = [math]::Floor(($leaf.NotAfter - (Get-Date)).TotalDays)

                Write-Host "`n--- Certificado do Servidor ---" -ForegroundColor White
                Write-Host "  Host:Porta    : ${hostName}:${port}"
                Write-Host "  Subject       : $($leaf.Subject)"
                Write-Host "  Emissor       : $($leaf.Issuer)"
                Write-Host "  Válido de     : $($leaf.NotBefore.ToString('yyyy-MM-dd HH:mm:ss'))"
                $expColor = if ($daysLeft -lt 0) { 'Red' } elseif ($daysLeft -lt 30) { 'Yellow' } else { 'Green' }
                Write-Host "  Expira em     : $($leaf.NotAfter.ToString('yyyy-MM-dd HH:mm:ss')) ($daysLeft dias)" -ForegroundColor $expColor
                Write-Host "  Thumbprint    : $($leaf.Thumbprint)"
                Write-Host "  Protocolo     : $($ssl.SslProtocol)"
                Write-Host "  SAN           : $sanText"
                Write-Host "  Validação TLS : $($script:LastTlsPolicyErrors) (Cadeia OK=$chainOk)"

                $chainRows = @()
                Write-Host "`n--- Cadeia de Certificação ---" -ForegroundColor White
                for ($i = 0; $i -lt $chainObj.ChainElements.Count; $i++) {
                    $c = $chainObj.ChainElements[$i].Certificate
                    $chainRows += [PSCustomObject]@{
                        Nivel   = $i
                        Subject = $c.Subject
                        Emissor = $c.Issuer
                        Expira  = $c.NotAfter.ToString('yyyy-MM-dd')
                    }
                }
                $chainRows | Format-Table Nivel, Subject, Emissor, Expira -Wrap | Out-String | ForEach-Object { Write-Host $_ }

                $tlsData = [PSCustomObject]@{
                    Alvo        = "${hostName}:${port}"
                    Subject     = $leaf.Subject
                    Emissor     = $leaf.Issuer
                    NotBefore   = $leaf.NotBefore.ToString('yyyy-MM-dd HH:mm:ss')
                    NotAfter    = $leaf.NotAfter.ToString('yyyy-MM-dd HH:mm:ss')
                    DiasRest    = $daysLeft
                    Thumbprint  = $leaf.Thumbprint
                    Protocolo   = "$($ssl.SslProtocol)"
                    SAN         = $sanText
                    ErrosTLS    = "$($script:LastTlsPolicyErrors)"
                    Cadeia      = $chainRows
                }
                Add-NetAdvRecord -Category 'TLS' -Data $tlsData -SummaryText "${hostName}:${port} | Expira em $daysLeft dias"
                Write-AuditLog -Action '[9.5.1] Inspeção TLS' -Result 'Sucesso' -Details "${hostName}:${port} dias=$daysLeft"
            } catch {
                Write-ErrMsg "Falha ao inspecionar TLS em ${hostName}:${port}: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.5.1] Inspeção TLS' -Result 'Erro' -Details $_.Exception.Message
            } finally {
                if ($ssl) { $ssl.Dispose() }
                if ($tcp) { $tcp.Close() }
            }
        }
        '2' {
            Write-WarnMsg 'ATENÇÃO: Captura de pacotes (netsh trace) grava tráfego de rede em arquivo .etl e pode consumir MUITO espaço em disco!'
            Write-WarnMsg 'Aviso de privacidade: capturas podem conter IPs, nomes de host e metadados sensíveis. Apague após análise.'
            $maxMbIn = (Read-Host 'Tamanho máximo do arquivo em MB [padrão: 250]').Trim()
            $maxMb = if ($maxMbIn -match '^\d+$' -and [int]$maxMbIn -ge 10 -and [int]$maxMbIn -le 4096) { [int]$maxMbIn } else { 250 }

            if (-not (Confirm-Action -Prompt "Confirmar início da captura (máx ${maxMb}MB)?" -RequireSim)) {
                Write-Info 'Captura cancelada pelo usuário.'
                Write-AuditLog -Action '[9.5.2] Iniciar captura netsh' -Result 'Cancelado' -Details 'Sem confirmação SIM'
                return
            }

            $etlPath = Join-Path $Script:ReportDir "Captura_$($Script:HostName)_$(Get-Date -Format 'yyyyMMdd_HHmmss').etl"
            try {
                Invoke-PlannedStep -Description "Iniciando captura nativa em: $etlPath (máx ${maxMb}MB)..." `
                    -CommandDisplay "netsh trace start capture=yes tracefile=`"$etlPath`" maxsize=$maxMb overwrite=yes" `
                    -ScriptBlock {
                        Initialize-Directory -Path $Script:ReportDir
                        & netsh.exe trace start capture=yes "tracefile=$etlPath" "maxsize=$maxMb" overwrite=yes | Out-Host
                        Write-Ok "Captura iniciada em: $etlPath"
                        Write-Info 'Quando reproduzir o problema, volte aqui e use [3] Parar captura.'
                    } | Out-Null

                if ($DryRun) {
                    Write-AuditLog -Action '[9.5.2] Iniciar captura netsh' -Result 'Simulado' -Details "max=${maxMb}MB"
                } else {
                    Write-AuditLog -Action '[9.5.2] Iniciar captura netsh' -Result 'Sucesso' -Details "arquivo=$etlPath max=${maxMb}MB"
                }
            } catch {
                Write-ErrMsg "Falha ao iniciar captura: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.5.2] Iniciar captura netsh' -Result 'Erro' -Details $_.Exception.Message
            }
        }
        '3' {
            Write-WarnMsg 'Encerrar a captura grava o buffer final no arquivo .etl (pode levar alguns segundos).'
            if (-not (Confirm-Action -Prompt 'Confirmar parada da captura netsh trace?' -RequireSim)) {
                Write-Info 'Operação cancelada.'
                Write-AuditLog -Action '[9.5.3] Parar captura netsh' -Result 'Cancelado' -Details 'Sem confirmação SIM'
                return
            }

            try {
                Invoke-PlannedStep -Description 'Parando captura nativa (netsh trace stop)...' `
                    -CommandDisplay 'netsh trace stop' `
                    -ScriptBlock {
                        & netsh.exe trace stop | Out-Host
                        Write-Ok 'Captura encerrada.'
                        Write-Host '  Dica para abrir no Wireshark:' -ForegroundColor Cyan
                        Write-Host '    Converta o arquivo .etl para .pcapng com etl2pcapng:' -ForegroundColor Gray
                        Write-Host '    etl2pcapng.exe arquivo.etl arquivo.pcapng' -ForegroundColor Gray
                        Write-Host '    (também pode ser aberto com pktmon etl2pcap no Windows 10/11: pktmon etl2pcap arquivo.etl -o arquivo.pcapng)' -ForegroundColor Gray
                    } | Out-Null

                if ($DryRun) {
                    Write-AuditLog -Action '[9.5.3] Parar captura netsh' -Result 'Simulado' -Details 'Modo DryRun'
                } else {
                    Write-AuditLog -Action '[9.5.3] Parar captura netsh' -Result 'Sucesso' -Details 'netsh trace stop'
                }
            } catch {
                Write-ErrMsg "Falha ao parar captura: $($_.Exception.Message)"
                Write-AuditLog -Action '[9.5.3] Parar captura netsh' -Result 'Erro' -Details $_.Exception.Message
            }
        }
    }
}

# ==============================================================================
# 6. Exportar resultados da Rede Avançada (TXT e JSON em reports\)
# ==============================================================================
function Export-NetAdvReport {
    Write-Section 'Rede Avançada > Exportar Relatório (TXT e JSON)'
    if ($Script:NetAdvHistory.Count -eq 0) {
        Write-WarnMsg 'Nenhum resultado de Rede Avançada foi coletado nesta sessão ainda.'
        Write-Info 'Execute uma ou mais opções [1] a [5] antes de exportar.'
        return
    }

    $stamp    = Get-Date -Format 'yyyyMMdd_HHmmss'
    $baseName = "RedeAvancada_$($Script:HostName)_$stamp"
    $txtFile  = Join-Path $Script:ReportDir "$baseName.txt"
    $jsonFile = Join-Path $Script:ReportDir "$baseName.json"

    if ($DryRun) {
        Write-DryMsg "Exportaria $($Script:NetAdvHistory.Count) registro(s) para:"
        Write-DryMsg "  TXT : $txtFile"
        Write-DryMsg "  JSON: $jsonFile"
        Write-AuditLog -Action '[9.6] Exportar Rede Avançada' -Result 'Simulado' -Details "Itens=$($Script:NetAdvHistory.Count)"
        return
    }

    try {
        Initialize-Directory -Path $Script:ReportDir

        $payload = [PSCustomObject]@{
            GeradoEm         = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            Hostname         = $Script:HostName
            Usuario          = $Script:UserName
            VersaoSuporteKit = $Script:Version
            TotalItens       = $Script:NetAdvHistory.Count
            Resultados       = @($Script:NetAdvHistory)
        }
        $payload | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $jsonFile -Encoding UTF8

        $sb = New-Object System.Text.StringBuilder
        $null = $sb.AppendLine('========================================================================')
        $null = $sb.AppendLine("  SUPORTEKIT v$($Script:Version) - RELATÓRIO DE REDE AVANÇADA")
        $null = $sb.AppendLine('========================================================================')
        $null = $sb.AppendLine("Gerado em : $($payload.GeradoEm)")
        $null = $sb.AppendLine("Hostname  : $($payload.Hostname)")
        $null = $sb.AppendLine("Usuário   : $($payload.Usuario)")
        $null = $sb.AppendLine("Itens     : $($payload.TotalItens)")
        $null = $sb.AppendLine('')

        foreach ($item in $Script:NetAdvHistory) {
            $null = $sb.AppendLine("------------------------------------------------------------------------")
            $null = $sb.AppendLine("[$($item.DataHora)] Categoria: $($item.Categoria) | $($item.Resumo)")
            $null = $sb.AppendLine("------------------------------------------------------------------------")
            if ($item.Dados -is [string]) {
                $null = $sb.AppendLine($item.Dados)
            } else {
                $null = $sb.AppendLine(($item.Dados | Format-List | Out-String).Trim())
            }
            $null = $sb.AppendLine('')
        }

        $sb.ToString() | Set-Content -LiteralPath $txtFile -Encoding UTF8
        Write-Ok 'Relatório de Rede Avançada exportado com sucesso!'
        Write-Host "  TXT : $txtFile" -ForegroundColor Green
        Write-Host "  JSON: $jsonFile" -ForegroundColor Green
        Write-AuditLog -Action '[9.6] Exportar Rede Avançada' -Result 'Sucesso' -Details "Arquivos: $baseName.txt / .json"
    } catch {
        Write-ErrMsg "Falha ao exportar relatório de Rede Avançada: $($_.Exception.Message)"
        Write-AuditLog -Action '[9.6] Exportar Rede Avançada' -Result 'Erro' -Details $_.Exception.Message
    }
}

# ==============================================================================
# Submenu principal de Rede Avançada
# ==============================================================================
function Invoke-NetworkAdvancedMenu {
    do {
        Clear-Host
        $modeText  = if ($DryRun) { 'DRY-RUN (SIMULAÇÃO)' } else { 'NORMAL' }
        $modeColor = if ($DryRun) { 'Yellow' } else { 'Green' }
        $bar       = '═' * $Script:UiWidth

        Write-Host ''
        Write-Host '  ██████╗ ███████╗██████╗ ███████╗     █████╗ ██╗   ██╗ █████╗ ███╗   ██╗ ██████╗ █████╗ ██████╗  █████╗ ' -ForegroundColor Magenta
        Write-Host '  ██╔══██╗██╔════╝██╔══██╗██╔════╝    ██╔══██╗██║   ██║██╔══██╗████╗  ██║██╔════╝██╔══██╗██╔══██╗██╔══██╗' -ForegroundColor Magenta
        Write-Host '  ██████╔╝█████╗  ██║  ██║█████╗      ███████║██║   ██║███████║██╔██╗ ██║██║     ███████║██║  ██║███████║' -ForegroundColor DarkMagenta
        Write-Host '  ██╔══██╗██╔══╝  ██║  ██║██╔══╝      ██╔══██║╚██╗ ██╔╝██╔══██║██║╚██╗██║██║     ██╔══██║██║  ██║██╔══██║' -ForegroundColor DarkMagenta
        Write-Host '  ██║  ██║███████╗██████╔╝███████╗    ██║  ██║ ╚████╔╝ ██║  ██║██║ ╚████║╚██████╗██║  ██║██████╔╝██║  ██║' -ForegroundColor DarkMagenta
        Write-Host '  ╚═╝  ╚═╝╚══════╝╚═════╝ ╚══════╝    ╚═╝  ╚═╝  ╚═══╝  ╚═╝  ╚═╝╚═╝  ╚═══╝ ╚═════╝╚═╝  ╚═╝╚═════╝ ╚═╝  ╚═╝' -ForegroundColor DarkMagenta
        Write-Host ''

        Write-Host "  ╔$bar╗" -ForegroundColor DarkCyan
        Write-Host '  ║  ' -NoNewline -ForegroundColor DarkCyan
        Write-Host 'HOST: ' -NoNewline -ForegroundColor DarkGray
        Write-Host ("{0,-22}" -f $Script:HostName) -NoNewline -ForegroundColor White
        Write-Host 'MODO: ' -NoNewline -ForegroundColor DarkGray
        Write-Host ("{0,-24}" -f $modeText) -NoNewline -ForegroundColor $modeColor
        Write-Host 'ITENS COLETADOS: ' -NoNewline -ForegroundColor DarkGray
        Write-Host ("{0,-21}" -f $Script:NetAdvHistory.Count) -NoNewline -ForegroundColor White
        Write-Host '║' -ForegroundColor DarkCyan
        Write-Host "  ╠$bar╣" -ForegroundColor DarkCyan

        Write-MenuItem -Key '1' -Title 'Rota e conectividade'        -Desc 'Rotas IPv4/métrica, traceroute e teste de portas TCP' -KeyColor 'Magenta'
        Write-MenuItem -Key '2' -Title 'DNS e resolução'             -Desc 'A, AAAA, CNAME, MX, NS, PTR e comparativo externo' -KeyColor 'Magenta'
        Write-MenuItem -Key '3' -Title 'MTU e fragmentação'          -Desc 'Descoberta de Path MTU com bit DF (busca binária)' -KeyColor 'Magenta'
        Write-MenuItem -Key '4' -Title 'Adaptadores, VPN e proxy'    -Desc 'Drivers, WinHTTP/WinINET/PAC/WPAD e conexões + PID' -KeyColor 'Magenta'
        Write-MenuItem -Key '5' -Title 'Certificados TLS e captura'  -Desc 'Cadeia/SAN/expiração TLS e netsh trace (confirmação SIM)' -KeyColor 'Magenta'
        Write-Host "  ╠$bar╣" -ForegroundColor DarkCyan
        Write-MenuItem -Key '6' -Title 'Exportar resultados'         -Desc 'Salva coleta da Rede Avançada em .txt e .json (reports\)' -KeyColor 'Green'
        Write-MenuItem -Key '0' -Title 'Voltar ao menu principal'    -Desc 'Retorna à tela inicial do SuporteKit' -KeyColor 'Red'
        Write-Host "  ╚$bar╝" -ForegroundColor DarkCyan
        Write-Host ''

        $opt = (Read-Host '  Selecione uma opção').Trim()
        switch ($opt) {
            '1' { Invoke-NetAdvRoutes;        Pause-Menu }
            '2' { Invoke-NetAdvDns;           Pause-Menu }
            '3' { Invoke-NetAdvMtu;           Pause-Menu }
            '4' { Invoke-NetAdvAdaptersProxy; Pause-Menu }
            '5' { Invoke-NetAdvTlsAndCapture; Pause-Menu }
            '6' { Export-NetAdvReport;        Pause-Menu }
            '0' { Write-Info 'Retornando ao menu principal.' }
            default {
                Write-WarnMsg "Opção inválida: '$opt'."
                Start-Sleep -Seconds 1
            }
        }
    } while ($opt -ne '0')
}
