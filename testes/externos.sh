#!/bin/bash
# Testes externos executados a partir do cliente ext (203.0.113.50)
set -u

GW_PUBLIC_IP="203.0.113.1"
WEB_PRIVATE_IP="10.10.1.80"
SSH_USER="lsor"
SSH_PORT="2222"
PASS=0
FAIL=0

report_ok() {
    echo "[$1] OK - $2"
    PASS=$((PASS + 1))
}

report_fail() {
    echo "[$1] FALHOU - $2"
    FAIL=$((FAIL + 1))
}

echo "=== Testes Externos (origem: ext / $(hostname -I | xargs)) ==="
echo "Data: $(date -Iseconds)"
echo ""

# T6: HTTP via DNAT no IP publico do gw -> mesma pagina do T1
T6_CODE=$(curl -sS -o /tmp/t6_body.html -w "%{http_code}" "http://${GW_PUBLIC_IP}/" 2>/tmp/t6_err)
if [ "$T6_CODE" = "200" ] \
    && grep -q "Luisa Mary" /tmp/t6_body.html \
    && grep -q "Erik Jhonata" /tmp/t6_body.html; then
    report_ok "T6" "HTTP ${T6_CODE} em http://${GW_PUBLIC_IP}/ via DNAT com pagina da dupla"
else
    report_fail "T6" "Esperado HTTP 200 com nomes da dupla (obtido HTTP ${T6_CODE})"
fi

# T7: SSH via DNAT na porta 2222 -> bastion
T7_OUT=$(ssh -p "${SSH_PORT}" -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/tmp/known_hosts_t7 -o ConnectTimeout=5 "${SSH_USER}@${GW_PUBLIC_IP}" hostname 2>&1)
T7_RC=$?
if [ $T7_RC -eq 0 ] && [ "$(echo "$T7_OUT" | tail -n1 | tr -d '\r')" = "bastion" ]; then
    report_ok "T7" "SSH por chave em -p ${SSH_PORT} ${SSH_USER}@${GW_PUBLIC_IP} retornou 'bastion'"
else
    report_fail "T7" "rc=${T7_RC}, saida: ${T7_OUT}"
fi

# T8: Varredura completa NMAP -> abertas apenas 80 e 2222
echo "[T8] Executando nmap -Pn -p- ${GW_PUBLIC_IP} (pode levar alguns segundos)..."
T8_NMAP=$(nmap -Pn -p- "${GW_PUBLIC_IP}" 2>&1)
echo "$T8_NMAP" > /tmp/t8_nmap.txt
OPEN_PORTS=$(echo "$T8_NMAP" | awk '/^[0-9]+\/tcp[[:space:]]+open/ {split($1,a,"/"); print a[1]}' | sort -n | tr '\n' ',' | sed 's/,$//')
if [ "$OPEN_PORTS" = "80,2222" ]; then
    report_ok "T8" "Apenas as portas TCP 80 e 2222 estao abertas em ${GW_PUBLIC_IP}"
else
    report_fail "T8" "Portas TCP abertas inesperadas: '${OPEN_PORTS}' (esperado: '80,2222')"
fi

# T9: Ping ao IP privado da DMZ deve falhar
T9_OUT=$(ping -c 2 -W 2 "${WEB_PRIVATE_IP}" 2>&1)
T9_RC=$?
if [ $T9_RC -ne 0 ]; then
    T9_REASON=$(echo "$T9_OUT" | tail -n 2 | tr '\n' ' ')
    report_ok "T9" "IP privado ${WEB_PRIVATE_IP} inalcancavel a partir da Internet (${T9_REASON})"
else
    report_fail "T9" "IP privado ${WEB_PRIVATE_IP} respondeu ao ping da Internet!"
fi

echo ""
echo "Resumo externos: ${PASS} OK, ${FAIL} FALHOU"
echo "Nota T10: valide o log /var/log/nginx/lsor_access.log no container 'web' para confirmar origem 203.0.113.50."
rm -f /tmp/t6_body.html /tmp/t6_err /tmp/known_hosts_t7
[ $FAIL -eq 0 ]
