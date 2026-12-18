#!/bin/bash
set -euo pipefail

# Limpa regras anteriores (preservando chains internas de DNS do Docker em nat OUTPUT)
iptables -F
iptables -X
iptables -t nat -F PREROUTING
iptables -t nat -F POSTROUTING

# Politicas padrao restritivas
iptables -P INPUT DROP
iptables -P FORWARD DROP
iptables -P OUTPUT ACCEPT

# ==============================================================================
# INPUT: trafego destinado ao proprio gateway
# ==============================================================================
iptables -A INPUT -i lo -j ACCEPT
iptables -A INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# Permite diagnostico ICMP (ping) apenas a partir das redes internas (DMZ e LAN)
iptables -A INPUT -i eth1 -p icmp --icmp-type echo-request -j ACCEPT
iptables -A INPUT -i eth2 -p icmp --icmp-type echo-request -j ACCEPT

# ==============================================================================
# NAT: DNAT (publicacao de servicos da DMZ) e MASQUERADE (saida da LAN)
# ==============================================================================
# HTTP publico: 203.0.113.1:80 -> web (10.10.1.80:80)
iptables -t nat -A PREROUTING -i eth0 -d 203.0.113.1 -p tcp --dport 80 \
    -j DNAT --to-destination 10.10.1.80:80

# SSH publico: 203.0.113.1:2222 -> bastion (10.10.1.22:22)
iptables -t nat -A PREROUTING -i eth0 -d 203.0.113.1 -p tcp --dport 2222 \
    -j DNAT --to-destination 10.10.1.22:22

# MASQUERADE para a LAN sair pela eth0 (nao afeta o DNAT eth0 -> eth1,
# preservando o IP do cliente 203.0.113.50 nos logs do NGINX - T10)
iptables -t nat -A POSTROUTING -s 10.10.2.0/24 -o eth0 -j MASQUERADE

# ==============================================================================
# FORWARD: politica padrao DROP, liberando apenas o estritamente necessario
# ==============================================================================
# Respostas de conexoes ja estabelecidas ou relacionadas
iptables -A FORWARD -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT

# Internet (eth0) -> DMZ (eth1): SOMENTE HTTP (web:80) e SSH (bastion:22)
iptables -A FORWARD -i eth0 -o eth1 -d 10.10.1.80 -p tcp --dport 80 \
    -m conntrack --ctstate NEW -j ACCEPT
iptables -A FORWARD -i eth0 -o eth1 -d 10.10.1.22 -p tcp --dport 22 \
    -m conntrack --ctstate NEW -j ACCEPT

# LAN (eth2) -> DMZ (eth1): administracao acessa web e bastion
iptables -A FORWARD -i eth2 -o eth1 -s 10.10.2.0/24 -d 10.10.1.0/24 \
    -m conntrack --ctstate NEW -j ACCEPT

# LAN (eth2) -> Internet (eth0): saida mascarada
iptables -A FORWARD -i eth2 -o eth0 -s 10.10.2.0/24 \
    -m conntrack --ctstate NEW -j ACCEPT

# DMZ (eth1) -> LAN (eth2): explicitamente bloqueado (tambem coberto pelo DROP)
iptables -A FORWARD -i eth1 -o eth2 -m conntrack --ctstate NEW -j DROP

# ==============================================================================
# Bonus T11: interface bridged (gw[bridged]="true" + gw[port]="8080:80/tcp")
# Descobre dinamicamente qual interface e a bridged (normalmente eth3)
# ==============================================================================
BRIDGED_IF="$(ip -o route show default 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')"
if [ -z "$BRIDGED_IF" ] || [ "$BRIDGED_IF" = "eth0" ] || [ "$BRIDGED_IF" = "eth1" ] || [ "$BRIDGED_IF" = "eth2" ]; then
    BRIDGED_IF="$(ip -o -4 addr show | awk '$2 ~ /^eth/ && $2 != "eth0" && $2 != "eth1" && $2 != "eth2" {print $2; exit}')"
fi

if [ -n "$BRIDGED_IF" ]; then
    iptables -t nat -A PREROUTING -i "$BRIDGED_IF" -p tcp --dport 80 \
        -j DNAT --to-destination 10.10.1.80:80
    iptables -A FORWARD -i "$BRIDGED_IF" -o eth1 -d 10.10.1.80 -p tcp --dport 80 \
        -m conntrack --ctstate NEW -j ACCEPT
    echo "BRIDGED_IF=$BRIDGED_IF (DNAT :80 -> 10.10.1.80:80 ativo)" > /var/log/lsor-firewall.log
else
    echo "BRIDGED_IF=none" > /var/log/lsor-firewall.log
fi
