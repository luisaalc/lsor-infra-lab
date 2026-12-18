# LSOR · Publicação Web e SSH com DMZ, NAT (DNAT) e Firewall (Kathará)

Laboratório reproduzível que publica um servidor HTTP (**NGINX**) e um servidor SSH endurecido (**OpenSSH**) em uma **DMZ** protegida por **NAT (DNAT/MASQUERADE)** e firewall **iptables** com política padrão `DROP`, utilizando imagens Docker customizadas publicadas no Docker Hub.

## Integrantes da Dupla

- **Luisa Mary Alcântara da Silva** — `lmas7@aluno.ifal.edu.br`
- **Erik Jhonata Victal da Silva** — `ejvs2@aluno.ifal.edu.br`

## Links Publicados

- **Repositório GitHub (tag `v1.0`):** https://github.com/luisaalc/lsor-infra-lab (release/tag `v1.0`)
- **Docker Hub (`lsor-web`):** https://hub.docker.com/r/luisaalc/lsor-web (`luisaalc/lsor-web:1.0`)
- **Docker Hub (`lsor-tools`):** https://hub.docker.com/r/luisaalc/lsor-tools (`luisaalc/lsor-tools:1.0`)

---

## Inspeção Inicial do Ambiente (`kathara/base`)

Antes de construir os `Dockerfile`s, verificamos o que já existe na imagem `kathara/base` (**Debian GNU/Linux 12 bookworm**):

```bash
docker run --rm kathara/base sh -c 'for t in sshd ssh ssh-keygen iptables nginx nmap tcpdump curl ping; do echo -n $t:; command -v $t || echo MISSING; done'
```

| Ferramenta | Presente em `kathara/base`? | Decisão |
| --- | --- | --- |
| `sshd`, `ssh`, `ssh-keygen` | Sim (`/usr/sbin/sshd`, `/usr/bin/ssh`, `/usr/bin/ssh-keygen`) | Usados diretamente no `bastion` (com `Include /etc/ssh/sshd_config.d/*.conf` já ativo na linha 12) |
| `iptables` | Sim (`/usr/sbin/iptables`) | Usado diretamente no `gw` |
| `tcpdump`, `curl`, `ping`, `ip`, `ss`, `python3` | Sim | Usados nos clientes e na coleta de evidências |
| `nginx` | **Não** (`MISSING`) | Instalado em `luisaalc/lsor-web:1.0` com site e server block via `COPY` |
| `nmap` | **Não** (`MISSING`) | Instalado em `luisaalc/lsor-tools:1.0` |

> **Observação importante:** a imagem `kathara/base` contém chaves de host SSH pré-geradas em `/etc/ssh/ssh_host_*`. Por isso, `bastion.startup` remove esses arquivos e executa `ssh-keygen -A` em todo boot, garantindo que nenhuma chave de host seja reutilizada ou embutida em imagem.

---

## 5W1H (Visão de Pássaro)

### HTTP (Hypertext Transfer Protocol)

| Pergunta | Resposta |
| --- | --- |
| **What (O quê?)** | Protocolo de camada de aplicação (RFC 9110) baseado em requisição/resposta para entrega de páginas HTML, ativos estáticos e APIs JSON. |
| **Who (Quem?)** | Cliente HTTP (`curl`, navegador em `admin`/`ext`/host) e servidor NGINX (`web`). |
| **Where (Onde?)** | Executado em `web` (`10.10.1.80:80`) na DMZ; publicado externamente em `203.0.113.1:80` (e `localhost:8080` no bônus T11). |
| **When (Quando?)** | A cada acesso a `/`, `/api/status` ou caminhos inexistentes (`404`). |
| **Why (Por quê?)** | Publicar o site institucional e o endpoint de monitoramento da organização sem expor a rede interna (LAN). |
| **How (Como?)** | Sobre TCP/80 em **texto claro** (sem TLS), encaminhado pelo `gw` via DNAT preservando o IP de origem do cliente (`203.0.113.50`). |

### SSH (Secure Shell)

| Pergunta | Resposta |
| --- | --- |
| **What (O quê?)** | Protocolo criptografado de camada de aplicação (RFC 4251–4254) para administração remota segura e execução de comandos. |
| **Who (Quem?)** | Administrador (`admin` na LAN ou `ext` via Internet) autenticando-se como usuário `lsor` no `bastion`. |
| **Where (Onde?)** | Executado no `bastion` (`10.10.1.22:22`) na DMZ; publicado externamente em `203.0.113.1:2222`. |
| **When (Quando?)** | Sempre que o administrador precisa gerenciar o ambiente remotamente ou validar acesso seguro. |
| **Why (Por quê?)** | Proteger credenciais, comandos e saídas contra interceptação (*sniffing*) e adulteração, evitando exposição de logins por senha. |
| **How (Como?)** | Sobre TCP/22 (mapeada externamente para TCP/2222 via DNAT), com troca de chaves Diffie-Hellman (`curve25519`), cifra autenticada (ex.: `chacha20-poly1305`), **somente chave pública** (`Ed25519`), `PermitRootLogin no` e `AllowUsers lsor`. |

---

## Justificativas de Implementação (Visão de Peixe)

1. **Imagens customizadas no Docker Hub (`R1`)**
   - `luisaalc/lsor-web:1.0` embute o NGINX, o site (`index.html`, `404.html`) e o server block (`lsor.conf`) via `COPY`, com `nginx -t` validado já no build.
   - `luisaalc/lsor-tools:1.0` adiciona apenas `nmap` sobre `kathara/base` para manter a imagem enxuta.
2. **NGINX (`R2`)**
   - Server block dedicado (`/etc/nginx/sites-available/lsor.conf`) com `server_name lsor.local`, `server_tokens off`, logs exclusivos (`/var/log/nginx/lsor_access.log` e `lsor_error.log`), endpoint JSON exato (`location = /api/status`) e página `404` personalizada (`internal`).
3. **Hardening do OpenSSH (`R3`)**
   - Configuração isolada em `/etc/ssh/sshd_config.d/99-lsor-hardening.conf` (incluída no topo de `/etc/ssh/sshd_config`, garantindo precedência em OpenSSH onde vale o *first-match*).
   - Diretivas aplicadas: `PermitRootLogin no`, `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PermitEmptyPasswords no`, `PubkeyAuthentication yes`, `AuthenticationMethods publickey`, `AllowUsers lsor`, `X11Forwarding no`, `AllowTcpForwarding no`, `MaxAuthTries 3`, `LoginGraceTime 30`.
   - Usuário `lsor` criado com senha travada (`passwd -l lsor`).
   - Chaves de host sempre recriadas no boot (`rm -f /etc/ssh/ssh_host_* && ssh-keygen -A`).
4. **Estratégia de distribuição de chaves SSH (escolha e riscos)**
   - **Escolha:** geração de um par **Ed25519** no boot em `admin` e `ext` e troca **exclusivamente da chave pública** pela pasta compartilhada `/shared/ssh_pubkeys/` do Kathará. Um laço leve em segundo plano no `bastion` sincroniza as chaves públicas em `/home/lsor/.ssh/authorized_keys` de forma atômica, eliminando condições de corrida na ordem de inicialização dos containers.
   - **Por quê:** nenhuma chave privada é versionada no GitHub (boa prática de segurança) e `kathara lstart` continua 100% automático.
   - **Riscos e mitigações:** qualquer dispositivo que monte `/shared` poderia escrever em `/shared/ssh_pubkeys/` e injetar uma chave pública autorizada no `bastion`. Em produção real, **não** se usa pasta compartilhada: as chaves públicas são provisionadas via gerenciador de configuração (Ansible/cloud-init), bastião PKI/CA SSH ou cofre de segredos, e as chaves privadas ficam em hardware tokens/agentes locais com *passphrase*. Além disso, como as chaves de host do `bastion` são recriadas a cada boot, clientes precisam atualizar o `known_hosts` (no lab usamos `UserKnownHostsFile` temporário com `StrictHostKeyChecking=accept-new`).
5. **Roteador, NAT e Firewall (`R4`)**
   - `gw[sysctl]="net.ipv4.ip_forward=1"` no `lab.conf` ativa o encaminhamento IPv4 (no container sem privilégio `/proc/sys` é somente leitura; por isso `gw.startup` apenas valida o valor em vez de chamar `sysctl -w`).
   - `gw/etc/lsor/firewall.sh` limpa apenas `filter` e `PREROUTING`/`POSTROUTING` da tabela `nat` (preservando o DNS interno `127.0.0.11` do Docker).
   - **DNAT:** `203.0.113.1:80 → 10.10.1.80:80` e `203.0.113.1:2222 → 10.10.1.22:22` na `eth0`.
   - **MASQUERADE:** aplicado **apenas** em `-s 10.10.2.0/24 -o eth0`. Como o tráfego DNAT `eth0 → eth1` não sofre SNAT, o NGINX registra o IP real do cliente externo (`203.0.113.50`, teste **T10**).
   - **Políticas padrão:** `INPUT DROP` e `FORWARD DROP`, liberando apenas `ESTABLISHED,RELATED`, `eth0 → eth1` para `web:80` e `bastion:22`, `eth2 → eth1` (LAN → DMZ) e `eth2 → eth0` (LAN → Internet), além de bloqueio explícito `DMZ → LAN` para novas conexões.
   - **Bônus T11:** `gw/etc/lsor/firewall.sh` detecta automaticamente a interface *bridged* (`eth3` no ambiente validado) e cria o DNAT `:80 → 10.10.1.80:80` e a liberação correspondente no `FORWARD`.

---

## Tabela de Endereçamento

| Dispositivo | Interface → domínio | Endereço IP | Rota padrão | Imagem | Função |
| --- | --- | --- | --- | --- | --- |
| `ext` | `eth0 → inet` | `203.0.113.50/24` | *(não tem)* | `luisaalc/lsor-tools:1.0` | Cliente na "Internet" |
| `gw` | `eth0 → inet` | `203.0.113.1/24` | *(bônus: `eth3` bridged)* | `kathara/base` | Roteador, NAT e firewall |
| `gw` | `eth1 → dmz` | `10.10.1.1/24` | — | `kathara/base` | Gateway da DMZ |
| `gw` | `eth2 → lan` | `10.10.2.1/24` | — | `kathara/base` | Gateway da LAN |
| `web` | `eth0 → dmz` | `10.10.1.80/24` | `via 10.10.1.1` | `luisaalc/lsor-web:1.0` | Servidor HTTP (NGINX) |
| `bastion` | `eth0 → dmz` | `10.10.1.22/24` | `via 10.10.1.1` | `kathara/base` | Servidor SSH (OpenSSH) |
| `admin` | `eth0 → lan` | `10.10.2.10/24` | `via 10.10.2.1` | `luisaalc/lsor-tools:1.0` | Estação do administrador |

`203.0.113.0/24` é a faixa reservada **TEST-NET-3** (RFC 5737) para documentação e testes. O dispositivo `ext` não possui rota padrão nem rota para `10.10.0.0/16`, enxergando apenas o IP público `203.0.113.1`.

---

## Estrutura do Repositório

```text
lab.conf
ext.startup  gw.startup  web.startup  bastion.startup  admin.startup
gw/etc/lsor/firewall.sh
web/etc/lsor/LEIA-ME.txt
bastion/etc/ssh/sshd_config.d/99-lsor-hardening.conf
imagens/lsor-web/Dockerfile       # + lsor.conf e site/ (index.html, 404.html)
imagens/lsor-tools/Dockerfile
testes/internos.sh
testes/externos.sh
evidencias/                       # saídas dos testes, .pcap e NMAP
README.md
```

---

## Como Executar o Laboratório

Pré-requisitos: **Docker** e **Kathará** instalados (não é necessário rodar `docker build` — as imagens são baixadas diretamente do Docker Hub).

```bash
git clone https://github.com/luisaalc/lsor-infra-lab.git
cd lsor-infra-lab
git checkout v1.0
kathara lstart
```

Para confirmar que as imagens são baixadas do Docker Hub mesmo sem cache local:

```bash
docker rmi luisaalc/lsor-web:1.0 luisaalc/lsor-tools:1.0
kathara lstart
```

Para encerrar e limpar o cenário:

```bash
kathara lclean
```

---

## Como Executar os Testes e Coletar Evidências

### Testes internos (`T1`–`T5`, no `admin`)

```bash
cp testes/internos.sh shared/internos.sh
kathara exec admin -- bash /shared/internos.sh
```

### Testes externos (`T6`–`T9`, no `ext`)

```bash
cp testes/externos.sh shared/externos.sh
kathara exec ext -- bash /shared/externos.sh
```

*(A varredura `nmap -Pn -p- 203.0.113.1` do `T8` leva ~105 segundos porque o firewall descarta silenciosamente as 65.533 portas não publicadas na política `INPUT DROP`. Ao finalizar, remova os arquivos copiados de `shared/` se desejar.)*

### Validação do log no `web` (`T10`)

```bash
kathara exec web -- tail -n 10 /var/log/nginx/lsor_access.log
```

A requisição feita por `ext` deve registrar origem **`203.0.113.50`**, comprovando que o DNAT preserva o IP real do cliente.

### Teste bônus (`T11`)

Com o cenário ativo (`gw[bridged]="true"` e `gw[port]="8080:80/tcp"`), abra em outro dispositivo da mesma rede local (ou no próprio host):

```text
http://<IP-do-host>:8080/
http://<IP-do-host>:8080/api/status
```

### Evidências versionadas em `evidencias/`

- `evidencias/testes_internos.txt` — saída do `testes/internos.sh` (`T1`–`T5`)
- `evidencias/testes_externos.txt` — saída do `testes/externos.sh` (`T6`–`T9`)
- `evidencias/nmap_externo.txt` — saída do `nmap -Pn -p- 203.0.113.1` (`T8`)
- `evidencias/t10_nginx_access.log` — log exclusivo do NGINX comprovando origem `203.0.113.50` (`T10`)
- `evidencias/http_texto_claro.pcap` — captura na `eth0` do `gw` mostrando HTTP (`GET / HTTP/1.1` e HTML) em texto claro
- `evidencias/ssh_cifrado.pcap` — captura na `eth0` do `gw` mostrando negociação SSH seguida de carga cifrada na porta `2222`

---

## Como Construir e Publicar as Imagens (Referência)

```bash
docker login
docker build -t luisaalc/lsor-web:1.0 imagens/lsor-web
docker build -t luisaalc/lsor-tools:1.0 imagens/lsor-tools
docker push luisaalc/lsor-web:1.0
docker push luisaalc/lsor-tools:1.0
```
