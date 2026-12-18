#!/bin/bash
# Testes internos executados a partir da estacao admin (10.10.2.10)
set -u

WEB_IP="10.10.1.80"
BASTION_IP="10.10.1.22"
SSH_USER="lsor"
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

echo "=== Testes Internos (origem: admin / $(hostname -I | xargs)) ==="
echo "Data: $(date -Iseconds)"
echo ""

# T1: Pagina inicial HTTP 200 com nome dos integrantes
T1_CODE=$(curl -sS -o /tmp/t1_body.html -w "%{http_code}" "http://${WEB_IP}/" 2>/tmp/t1_err)
if [ "$T1_CODE" = "200" ] \
    && grep -q "Luisa Mary" /tmp/t1_body.html \
    && grep -q "Erik Jhonata" /tmp/t1_body.html; then
    report_ok "T1" "HTTP ${T1_CODE} em http://${WEB_IP}/ com nomes dos dois integrantes"
else
    report_fail "T1" "Esperado HTTP 200 com nomes da dupla (obtido HTTP ${T1_CODE})"
fi

# T2: Endpoint /api/status respondendo JSON valido
T2_HEADERS=$(curl -sS -D - -o /tmp/t2_body.json -w "%{http_code}" "http://${WEB_IP}/api/status" 2>/tmp/t2_err)
T2_CODE=$(echo "$T2_HEADERS" | tail -n1)
if [ "$T2_CODE" = "200" ] \
    && python3 -c "import json; d=json.load(open('/tmp/t2_body.json')); assert 'status' in d" 2>/dev/null; then
    report_ok "T2" "HTTP ${T2_CODE} com JSON valido: $(cat /tmp/t2_body.json)"
else
    report_fail "T2" "Esperado HTTP 200 com JSON valido (obtido HTTP ${T2_CODE}, corpo: $(cat /tmp/t2_body.json 2>/dev/null))"
fi

# T3: Caminho inexistente retorna 404 com pagina personalizada
T3_CODE=$(curl -sS -o /tmp/t3_body.html -w "%{http_code}" "http://${WEB_IP}/recurso-inexistente-lsor" 2>/tmp/t3_err)
if [ "$T3_CODE" = "404" ] && grep -qi "lsor.local" /tmp/t3_body.html && grep -qi "personalizada" /tmp/t3_body.html; then
    report_ok "T3" "HTTP ${T3_CODE} com pagina 404 personalizada de lsor.local"
else
    report_fail "T3" "Esperado HTTP 404 com pagina personalizada (obtido HTTP ${T3_CODE})"
fi

# T4: SSH com chave publica (sem pedir senha) -> hostname = bastion
T4_OUT=$(ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=/tmp/known_hosts_t4 -o ConnectTimeout=5 "${SSH_USER}@${BASTION_IP}" hostname 2>&1)
T4_RC=$?
if [ $T4_RC -eq 0 ] && [ "$(echo "$T4_OUT" | tail -n1 | tr -d '\r')" = "bastion" ]; then
    report_ok "T4" "SSH por chave publica em ${SSH_USER}@${BASTION_IP} retornou 'bastion' sem senha"
else
    report_fail "T4" "rc=${T4_RC}, saida: ${T4_OUT}"
fi

# T5: SSH sem chave publica -> Permission denied (publickey)
T5_OUT=$(ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password,keyboard-interactive -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o ConnectTimeout=5 "${SSH_USER}@${BASTION_IP}" hostname 2>&1)
T5_RC=$?
if [ $T5_RC -ne 0 ] && echo "$T5_OUT" | grep -q "Permission denied (publickey)"; then
    report_ok "T5" "Login sem chave publica recusado com 'Permission denied (publickey)'"
else
    report_fail "T5" "Esperado 'Permission denied (publickey)' (rc=${T5_RC}, saida: ${T5_OUT})"
fi

echo ""
echo "Resumo internos: ${PASS} OK, ${FAIL} FALHOU"
rm -f /tmp/t1_body.html /tmp/t1_err /tmp/t2_body.json /tmp/t2_err /tmp/t3_body.html /tmp/t3_err /tmp/known_hosts_t4
[ $FAIL -eq 0 ]
