# SuporteKit

Ferramenta de suporte e configuração para máquinas Windows (uso em bancada, N1 e N2), com **interface gráfica WPF** (`SuporteKit.lnk`), **menu interativo no console** (`SuporteKit-CMD.bat`), **modo CLI não-interativo**, auditoria em `.log` e modo de simulação `-DryRun`.

## Estrutura de Arquivos

```text
SuportKit/
├── SuporteKit.lnk          # Atalho gráfico (ícone SK, abre a GUI sem console de fundo)
├── SuporteKit-CMD.bat      # Launcher console clássico (abre o menu terminal e fecha o .bat)
├── Instalar-Atalho.bat     # Recria SuporteKit.lnk para o caminho atual (rede UNC/pendrive)
├── app/                    # Todos os scripts, módulos, ícone e documentação
│   ├── SuporteKit.GUI.bat  # Launcher elevado da interface gráfica (usado pelo .lnk)
│   ├── SuporteKit.GUI.ps1  # Interface gráfica WPF
│   ├── SuporteKit.ps1      # Menu interativo console, CLI e auditoria
│   ├── NetworkModule.ps1   # Módulo de Rede Avançada (opção [9])
│   ├── HardwareModule.ps1  # Saúde SMART/bateria, drivers/reboot, limpeza e restore point
│   ├── ReportModule.ps1    # Relatório HTML visual com abas/alertas e pacote ZIP
│   ├── SuporteKit.ico      # Ícone SK do atalho
│   └── README.md           # Esta documentação
├── logs/                   # Gerada em runtime na raiz (um .log por execução)
└── reports/                # Gerada em runtime na raiz (.txt, .json, .html e .zip)
```

## Requisitos

- Windows 10 ou Windows 11 (ou Windows Server compatível).
- Windows PowerShell 5.1 (nativo) ou PowerShell 7+.
- Privilégios de Administrador para ações de manutenção (Spooler, DHCP/Winsock, DISM/SFC, captura `netsh trace` e agendamento).

## Como Executar

### 1. Modo Normal (Interface Gráfica — padrão)
Dê duplo clique em **`SuporteKit.lnk`** (ícone **`SK`**). Ele chama `app\SuporteKit.GUI.bat`, solicita elevação UAC se necessário, abre a interface gráfica WPF (`app\SuporteKit.GUI.ps1`) sem janela de console de fundo e fecha o launcher.

### 1b. Modo Terminal / Console
Dê duplo clique em **`SuporteKit-CMD.bat`** (ou passe `-DryRun` / `-Action TicketPackage -CreateZip`). Ele eleva via UAC, abre o menu no console e fecha a janela do `.bat`.

### 2. Modo Simulação (`-DryRun`)
Para apenas visualizar os comandos e ações que seriam executados, sem alterar o sistema:

```bat
SuporteKit-CMD.bat -DryRun
```

Ou diretamente via PowerShell:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\app\SuporteKit.ps1 -DryRun
```

### 3. Modo não-interativo (CLI) para automação / RMM
```powershell
# Coleta pacote completo (TXT, JSON, HTML) e compacta em ZIP (incluindo o log)
.\app\SuporteKit.ps1 -Action TicketPackage -CreateZip -Quiet

# Outras ações disponíveis:
# QuickDiagnostics | TicketPackage | HardwareHealth | DriversAndReboot | Cleanup | FlushDns | RestartSpooler | RestorePoint
.\app\SuporteKit.ps1 -Action HardwareHealth -DryRun
```

### 4. Pastas personalizadas de logs/relatórios
```powershell
.\app\SuporteKit.ps1 -LogPath "D:\Suporte\Logs" -ReportPath "D:\Suporte\Reports"
```

## Publicação em Servidor de Arquivos (SMB / UNC)

1. Copie a pasta inteira para o compartilhamento (ex.: `\\servidor\SuporteKit`).
2. Dê duplo clique em **`Instalar-Atalho.bat`** uma única vez acessando pelo **caminho UNC** (`\\servidor\SuporteKit`). Ele recria automaticamente o `SuporteKit.lnk` apontando para o servidor com o ícone **`SK`**.
3. Ajuste as permissões da pasta:
   - **`app\`**: **Leitura** (evita alteração acidental dos scripts).
   - **`logs\`** e **`reports\`**: **Leitura + Gravação** (para gravar auditoria e relatórios).
4. Se o Windows exibir aviso de origem não confiável, adicione o endereço do servidor à zona **Intranet Local**.
5. Caso o UAC use uma conta administrativa diferente da conta logada, garanta que essa conta também tenha permissão de leitura no compartilhamento.

## Funcionalidades do Menu

| Opção | Descrição |
| :--- | :--- |
| `[1]` | **Diagnóstico rápido**: IP/Gateway, DNS, teste Ping e TCP (porta 443) para `1.1.1.1` e `8.8.8.8`, espaço em disco `C:`, uptime, versão do Windows, modelo e serial (BIOS). |
| `[2]` | **Coletar pacote para ticket**: gera `.txt`, `.json` e **`.html` visual com abas/alertas** em `reports\` (sistema, discos SMART, rede, serviços, Event Viewer, drivers/reboot e certificados TLS inspecionados), com opção de compactar em **`.zip`** (incluindo o `.log` da sessão). |
| `[3]` | **Limpar cache DNS e testar resolução**: executa `Clear-DnsClientCache` (equiv. `ipconfig /flushdns`) e testa resolução de `google.com`, `cloudflare.com` e `microsoft.com`. |
| `[4]` | **Reiniciar Spooler de impressão**: solicita confirmação (`S/N`) e reinicia o serviço `Spooler`. |
| `[5]` | **Renovar DHCP / resetar Winsock**: alerta sobre queda momentânea de rede e exige confirmação explícita (`SIM`). |
| `[6]` | **Verificar integridade de imagem/arquivos**: permite rodar `DISM /CheckHealth`, `DISM /ScanHealth`, `sfc /scannow` ou agendar tarefa única para rodar no próximo boot. |
| `[7]` | **Atalhos nativos**: abre `ncpa.cpl`, `msinfo32`, `eventvwr.msc`, `appwiz.cpl` e `services.msc`. |
| `[8]` | **Inventário rápido**: lista softwares instalados via Registro (evita `Win32_Product`, que é lento) e últimas atualizações (`Get-HotFix`), com opção de exportar em JSON. |
| `[9]` | **Rede avançada** (`NetworkModule.ps1`): abre submenu com rotas/traceroute/portas TCP, DNS completo/comparativo, Path MTU (DF), adaptadores/VPN/proxy/conexões TCP, certificados TLS, captura nativa (`netsh trace`) e exportação `.txt`/`.json`. |
| `[H]` | **Saúde de hardware** (`HardwareModule.ps1`): status SMART/confiabilidade dos discos (`Get-PhysicalDisk` / `Get-StorageReliabilityCounter`) e relatório de bateria (`powercfg /batteryreport`) em notebooks. |
| `[D]` | **Drivers e reboot pendente** (`HardwareModule.ps1`): lista dispositivos presentes com erro (`Get-PnpDevice`) e verifica pendências de reinicialização (`RebootPending`, `RebootRequired`, `PendingFileRenameOperations`). |
| `[L]` | **Limpeza segura** (`HardwareModule.ps1`): calcula o tamanho antes de limpar `%TEMP%`, `Windows\Temp`, cache do Windows Update (`SoftwareDistribution\Download`) e Lixeira, com seleção, `-DryRun`, confirmação `SIM` e oferta de ponto de restauração. |
| `[P]` | **Ponto de restauração** (`HardwareModule.ps1`): cria rapidamente um ponto via `Checkpoint-Computer` (também oferecido automaticamente antes de reset de Winsock, `DISM /ScanHealth`, `SFC /scannow` e limpeza). |
| `[0]` | **Sair**. |

### Submenu `[9]` — Rede Avançada

| Subopção | Descrição |
| :--- | :--- |
| `[1]` | **Rota e conectividade**: tabela de rotas IPv4 com métrica de interface, `tracert` com hops/timeout configuráveis e teste de portas TCP (padrão `443, 3389, 445, 53, 80`) com medição de latência. |
| `[2]` | **DNS e resolução**: consulta `A`, `AAAA`, `CNAME`, `MX`, `NS` e `PTR` via `Resolve-DnsName`, e compara o DNS da interface local contra resolvers externos (`1.1.1.1`, `8.8.8.8`) para detectar split-DNS, bloqueio ou cache antigo. |
| `[3]` | **MTU e fragmentação**: descoberta de Path MTU via busca binária usando `ping -n 1 -f -l` (bit DF), reportando o maior payload sem fragmentação e o MTU ideal. |
| `[4]` | **Adaptadores, VPN, proxy e conexões**: lista adaptadores físicos, virtuais e de VPN (status, MAC, IP, link, driver), estado de proxy (`WinHTTP`, `WinINET`/PAC/WPAD e variáveis `HTTP_PROXY`/`HTTPS_PROXY`) e conexões TCP `LISTEN`/`ESTABLISHED` com processo/PID. |
| `[5]` | **Certificados TLS e captura**: inspeciona cadeia TLS, emissor, SAN e expiração de um `host:porta`, além de iniciar/parar captura nativa (`netsh trace`) com confirmação explícita (`SIM`). |
| `[6]` | **Exportar resultados**: salva tudo o que foi coletado na sessão de Rede Avançada em `reports\RedeAvancada_<HOST>_<DATA>.txt` e `.json`. |

## Auditoria e Logs

Cada execução cria automaticamente um arquivo em `logs\SuporteKit_YYYYMMDD_HHmmss.log` contendo:
- Data e hora
- Hostname e usuário
- Modo (`Normal` ou `DryRun`)
- Opção executada
- Resultado (`Iniciada`, `Sucesso`, `Simulado`, `Cancelado`, `Erro`, `Encerrada`) e detalhes

## Riscos e Boas Práticas

- **Spooler `[4]`**: interrompe impressões em andamento. Confirme com o usuário antes de reiniciar.
- **DHCP / Winsock `[5]`**: derruba a conexão de rede momentaneamente (especialmente crítico em acessos remotos!). `netsh winsock reset` exige reinicialização do Windows para surtir efeito completo.
- **DISM / SFC `[6]`**: `ScanHealth` e `sfc /scannow` podem demorar vários minutos e gerar uso elevado de disco/CPU. Prefira `CheckHealth` primeiro ou agende fora do horário crítico.
- **Inventário `[8]`**: consulta apenas chaves `Uninstall` do Registro, evitando reconfiguração silenciosa de pacotes MSI causada por `Win32_Product`.
- **Segurança e privacidade na Rede Avançada `[9]`**:
  - Relatórios e logs podem conter **IPs internos/externos, hostnames, nomes de usuário, processos e detalhes de certificados**. Compartilhe apenas no canal seguro de chamados e exclua após o encerramento do ticket.
  - Capturas **`netsh trace`** podem crescer rapidamente em disco (padrão limitado a 250 MB) e capturar metadados/tráfego sensível. Sempre pare a captura após reproduzir o problema e converta para `.pcapng` com `pktmon etl2pcap arquivo.etl -o arquivo.pcapng` (Windows 10/11) ou `etl2pcapng.exe` caso precise abrir no Wireshark.
  - A inspeção TLS `[9.5.1]` aceita temporariamente cadeias inválidas apenas para exibir diagnóstico (expiração/erro/emissor); não deve ser tratada como validação de confiança em aplicações de produção.
