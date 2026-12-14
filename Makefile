CTL_SSH ?= ctl-nexo01
VAULT_PASS ?= ~/.nexo_vault_pass
ANSIBLE_DIR = ansible
HOST_NAME := $(shell hostname)

ifeq ($(HOST_NAME),ctl-nexo01)
  RUN_CTL = bash -lc
else
  RUN_CTL = ssh $(CTL_SSH)
endif

.PHONY: help up provision-local provision-cloud configure test lint destroy

help:
	@echo "Comandos disponibles - NEXO como Código:"
	@echo "  make up              - Construye toda la infraestructura (local + nube) y configura servicios"
	@echo "  make provision-local - Levanta las VMs locales con Vagrant (ejecutar en el host)"
	@echo "  make provision-cloud - Aprovisiona la infraestructura en Azure con OpenTofu"
	@echo "  make configure       - Ejecuta Ansible site.yml (idempotencia)"
	@echo "  make test            - Ejecuta pruebas de humo de Xalapa y Coatepec"
	@echo "  make lint            - Valida sintaxis de Ansible y detección de secretos (pre-commit)"
	@echo "  make destroy         - Destruye recursos de nube y VMs locales"
	@echo ""
	@echo "Desde el host, puedes sobreescribir el acceso SSH al nodo de control:"
	@echo "  make configure CTL_SSH=administrador@<IP_CTL>"

up: provision-local provision-cloud configure test

provision-local:
	@echo ">>> [1/4] Aprovisionando laboratorio local..."
	cd infra/local && vagrant up

provision-cloud:
	@echo ">>> [2/4] Aprovisionando nube pública (OpenTofu)..."
	$(RUN_CTL) "cd ~/nexo-como-codigo/infra/cloud && tofu init && tofu apply -auto-approve"

configure:
	@echo ">>> [3/4] Configurando servicios con Ansible..."
	$(RUN_CTL) "cd ~/nexo-como-codigo/$(ANSIBLE_DIR) && ansible-playbook site.yml --vault-password-file $(VAULT_PASS)"

test:
	@echo ">>> [4/4] Ejecutando pruebas de humo..."
	$(RUN_CTL) "cd ~/nexo-como-codigo && bash tests/smoke_tests.sh && bash tests/smoke_tests_coatepec.sh"

lint:
	@echo ">>> Validando sintaxis de Ansible y secretos..."
	$(RUN_CTL) "cd ~/nexo-como-codigo/$(ANSIBLE_DIR) && ansible-playbook site.yml --syntax-check --vault-password-file $(VAULT_PASS)"
	$(RUN_CTL) "cd ~/nexo-como-codigo && pre-commit run --all-files"

destroy:
	@echo ">>> Destruyendo recursos de nube pública..."
	$(RUN_CTL) "cd ~/nexo-como-codigo/infra/cloud && tofu destroy -auto-approve"
	@echo ">>> Destruyendo VMs del laboratorio local..."
	cd infra/local && vagrant destroy -f

.PHONY: deploy-all sync-config

deploy-all: provision-cloud sync-config

sync-config:
	@set -e; \
	TMP_VARS=$$(mktemp /tmp/nexo-cloud-XXXXXX.yml); \
	trap 'rm -f "$$TMP_VARS"' EXIT; \
	chmod 600 "$$TMP_VARS"; \
	IP_BIN=$$(readlink -f "$$(command -v ip)"); \
	for ip in 10.10.10.10 10.10.20.10 10.10.30.10 10.10.40.10; do \
	  ssh-keygen -R "$$ip" 2>/dev/null || true; \
	  DEV=$$($$IP_BIN route get "$$ip" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($$i=="dev") {print $$(i+1); exit}}' || true); \
	  [ -n "$$DEV" ] && sudo -n "$$IP_BIN" neigh del "$$ip" dev "$$DEV" 2>/dev/null || true; \
	done; \
	CLOUD_IP=$$(tofu -chdir=infra/cloud output -raw public_ip); \
	BLOB_CONN=$$(tofu -chdir=infra/cloud output -raw storage_connection_string); \
	ssh-keygen -R "$$CLOUD_IP" 2>/dev/null || true; \
	printf 'cloud_public_ip: "%s"\nvault_blob_connection_string: "%s"\n' "$$CLOUD_IP" "$$BLOB_CONN" > "$$TMP_VARS"; \
	cd ansible && ANSIBLE_HOST_KEY_CHECKING=False ansible-playbook site.yml $(if $(LIMIT),--limit $(LIMIT),) -e "@$$TMP_VARS" --vault-password-file ~/.nexo_vault_pass
