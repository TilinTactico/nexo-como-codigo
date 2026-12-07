#!/usr/bin/env bash
set -euo pipefail

STO_IP="${STO_IP:-10.10.20.10}"
DNS_IP="${DNS_IP:-10.10.10.10}"
DOMAIN="${DOMAIN:-sierraverde.test}"
VAULT_FILE="${VAULT_FILE:-$HOME/.nexo_vault_pass}"
ANSIBLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../ansible" && pwd)"

PASSED=0
FAILED=0

pass() {
  printf '[PASS] %s\n' "$1"
  PASSED=$((PASSED + 1))
}

fail() {
  printf '[FAIL] %s\n' "$1"
  FAILED=$((FAILED + 1))
}

run_coa() {
  ansible coatepec -i "${ANSIBLE_DIR}/inventory/hosts.ini" \
    --vault-password-file "${VAULT_FILE}" \
    -b -m shell -a "$1" 2>/dev/null | sed -n '2,$p'
}

echo "=== 1. Verificación RAID 1 y Almacenamiento NAS (${STO_IP}) ==="

if run_coa "cat /proc/mdstat" | grep -q 'active raid1'; then
  pass "Arreglo RAID 1 (/dev/md0) activo en coa-sto01"
else
  fail "Arreglo RAID 1 (/dev/md0) no está activo"
fi

if run_coa "mountpoint -q /srv/nas && echo OK" | grep -q 'OK'; then
  pass "Punto de montaje /srv/nas montado correctamente"
else
  fail "Punto de montaje /srv/nas no está montado"
fi

if run_coa "exportfs -v" | grep -q '/srv/nas/compartido'; then
  pass "Exportación NFS /srv/nas/compartido activa"
else
  fail "Exportación NFS /srv/nas/compartido no encontrada"
fi

if run_coa "test -x /usr/local/bin/nexo-backup.sh && crontab -l" | grep -q 'nexo-backup.sh'; then
  pass "Script de respaldo y tarea cron configurados"
else
  fail "Falta script de respaldo o tarea cron"
fi

echo ""
echo "=== 2. Verificación Servicios y Puertos NAS / Correo ==="

for svc in smbd nfs-kernel-server postfix dovecot opendkim; do
  if run_coa "systemctl is-active ${svc}" | grep -qx 'active'; then
    pass "Servicio ${svc} activo"
  else
    fail "Servicio ${svc} inactivo"
  fi
done

for port in 25 143 445 2049 8891; do
  if run_coa "ss -tln" | grep -q ":${port}[[:space:]]"; then
    pass "Puerto TCP ${port} en escucha (LISTEN)"
  else
    fail "Puerto TCP ${port} no está escuchando"
  fi
done

echo ""
echo "=== 3. Verificación OpenDKIM y Configuración DNS (${DOMAIN}) ==="

if run_coa "cat /etc/opendkim/unbound.conf" | grep -q "${DNS_IP}"; then
  pass "ResolverConfiguration de OpenDKIM apunta a ${DNS_IP}"
else
  fail "Falta /etc/opendkim/unbound.conf o no apunta a ${DNS_IP}"
fi

if run_coa "wc -c < /etc/opendkim/dns-records-${DOMAIN}.txt" | grep -vq '^0$'; then
  pass "Archivo de registros SPF/DKIM/DMARC generado"
else
  fail "No se encontró /etc/opendkim/dns-records-${DOMAIN}.txt"
fi

echo ""
echo "=========================================="
printf 'Resumen: %d aprobadas | %d fallidas\n' "${PASSED}" "${FAILED}"
echo "=========================================="

if (( FAILED > 0 )); then
  exit 1
fi
