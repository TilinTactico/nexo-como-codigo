#!/usr/bin/env bash
set -euo pipefail

# Pruebas de humo automatizadas - NEXO como Código (Sede Xalapa / IAM)
readonly DNS_IP="10.10.10.10"
readonly DOMAIN="sierraverde.test"
readonly LDAP_BASE_DN="dc=sierraverde,dc=test"
readonly TEST_USER="prueba.xalapa"
readonly TEST_USER_DN="uid=${TEST_USER},ou=xalapa,${LDAP_BASE_DN}"
readonly KC_HOST="auth.${DOMAIN}"
readonly KC_REALM="sierraverde"
readonly KC_CLIENT="portal-trazabilidad"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
VAULT_FILE="${REPO_ROOT}/ansible/group_vars/all/vault.yml"
VAULT_PASS_FILE="${HOME}/.nexo_vault_pass"

PASSED=0
FAILED=0
TMP_PW_FILE=""

cleanup() {
  if [[ -n "${TMP_PW_FILE}" && -f "${TMP_PW_FILE}" ]]; then
    rm -f "${TMP_PW_FILE}"
  fi
  unset TEST_USER_PASS || true
}
trap cleanup EXIT

pass() {
  printf '[ OK ] %s\n' "$1"
  PASSED=$((PASSED + 1))
}

fail() {
  printf '[FAIL] %s\n' "$1" >&2
  FAILED=$((FAILED + 1))
}

load_test_password() {
  if [[ -z "${TEST_USER_PASS:-}" && -f "${VAULT_FILE}" && -f "${VAULT_PASS_FILE}" ]]; then
    TEST_USER_PASS="$(ansible-vault view "${VAULT_FILE}" --vault-password-file "${VAULT_PASS_FILE}" \
      | python3 -c 'import sys, yaml; print(yaml.safe_load(sys.stdin).get("vault_test_user_pass", ""))')"
  fi

  if [[ -z "${TEST_USER_PASS:-}" ]]; then
    read -r -s -p "Contraseña de ${TEST_USER}: " TEST_USER_PASS
    echo ""
  fi

  TMP_PW_FILE="$(mktemp)"
  chmod 600 "${TMP_PW_FILE}"
  printf '%s' "${TEST_USER_PASS}" > "${TMP_PW_FILE}"
}

echo "=== 1. Verificación DNS interno (BIND9 @ ${DNS_IP}) ==="

if [[ "$(dig @"${DNS_IP}" "${KC_HOST}" +short | head -n 1)" == "${DNS_IP}" ]]; then
  pass "DNS A ${KC_HOST} -> ${DNS_IP}"
else
  fail "DNS A ${KC_HOST} no resolvió a ${DNS_IP}"
fi

if [[ "$(dig @"${DNS_IP}" "mail.${DOMAIN}" +short | head -n 1)" == "10.10.20.10" ]]; then
  pass "DNS A mail.${DOMAIN} -> 10.10.20.10"
else
  fail "DNS A mail.${DOMAIN} no resolvió a 10.10.20.10"
fi

if dig @"${DNS_IP}" "${DOMAIN}" MX +short | grep -q "mail.${DOMAIN}."; then
  pass "DNS MX ${DOMAIN} apunta a mail.${DOMAIN}."
else
  fail "DNS MX ${DOMAIN} inválido"
fi

if [[ "$(dig @"${DNS_IP}" -x "${DNS_IP}" +short | head -n 1)" == "xal-id01.${DOMAIN}." ]]; then
  pass "DNS PTR ${DNS_IP} -> xal-id01.${DOMAIN}."
else
  fail "DNS PTR ${DNS_IP} no resolvió a xal-id01.${DOMAIN}."
fi

if dig @"${DNS_IP}" debian.org +short | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$'; then
  pass "DNS reenvío externo (debian.org) operativo"
else
  fail "DNS reenvío externo (debian.org) falló"
fi

echo ""
echo "=== 2. Verificación OpenLDAP (ldap://${DNS_IP}) ==="

load_test_password

if ldapsearch -x -H "ldap://${DNS_IP}" -b "${LDAP_BASE_DN}" "(ou=xalapa)" dn 2>/dev/null \
  | grep -q "dn: ou=xalapa,${LDAP_BASE_DN}"; then
  pass "LDAP estructura base y ou=xalapa presentes"
else
  fail "LDAP no devolvió ou=xalapa"
fi

if [[ "$(ldapwhoami -x -H "ldap://${DNS_IP}" -D "${TEST_USER_DN}" -y "${TMP_PW_FILE}" 2>/dev/null || true)" == "dn:${TEST_USER_DN}" ]]; then
  pass "LDAP bind autenticado para ${TEST_USER}"
else
  fail "LDAP bind falló para ${TEST_USER}"
fi

echo ""
echo "=== 3. Verificación Keycloak SSO + Nginx HTTPS (${KC_HOST}) ==="

HTTP_CODE="$(curl -s -o /dev/null -w '%{http_code}' --resolve "${KC_HOST}:80:${DNS_IP}" "http://${KC_HOST}" || true)"
if [[ "${HTTP_CODE}" == "301" ]]; then
  pass "Nginx redirige HTTP (80) -> HTTPS (301)"
else
  fail "Nginx HTTP devolvió código ${HTTP_CODE} (esperado 301)"
fi

OIDC_CODE="$(curl -sk -o /dev/null -w '%{http_code}' --resolve "${KC_HOST}:443:${DNS_IP}" \
  "https://${KC_HOST}/realms/${KC_REALM}/.well-known/openid-configuration" || true)"
if [[ "${OIDC_CODE}" == "200" ]]; then
  pass "Keycloak HTTPS realm '${KC_REALM}' discovery responde 200 OK"
else
  fail "Keycloak discovery devolvió código ${OIDC_CODE} (esperado 200)"
fi

TOKEN_RESP="$(curl -sk --resolve "${KC_HOST}:443:${DNS_IP}" \
  -d "client_id=${KC_CLIENT}" \
  -d "username=${TEST_USER}" \
  --data-urlencode "password@${TMP_PW_FILE}" \
  -d "grant_type=password" \
  "https://${KC_HOST}/realms/${KC_REALM}/protocol/openid-connect/token" || true)"

if printf '%s' "${TOKEN_RESP}" | grep -q '"access_token"'; then
  pass "Keycloak SSO emitió JWT access_token para ${TEST_USER} (federado a OpenLDAP)"
else
  fail "Keycloak SSO no emitió access_token para ${TEST_USER}"
fi

echo ""
echo "=================================================="
printf 'Resumen: %d aprobadas | %d fallidas\n' "${PASSED}" "${FAILED}"
echo "=================================================="

if (( FAILED > 0 )); then
  exit 1
fi