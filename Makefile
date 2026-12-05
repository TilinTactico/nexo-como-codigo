VAULT_PASS ?= $(HOME)/.nexo_vault_pass
ANSIBLE_DIR = ansible

.PHONY: help up provision-local provision-cloud configure test destroy lint

help:
	@echo "Comandos disponibles - NEXO como Código:"
	@echo "  make up         - Levanta toda la infraestructura (local + nube) y configura servicios"
	@echo "  make configure  - Ejecuta solo Ansible (útil para validar idempotencia)"
	@echo "  make test       - Ejecuta pruebas de humo y conectividad"
	@echo "  make lint       - Valida sintaxis de Ansible y busca secretos con gitleaks"
	@echo "  make destroy    - Destruye todos los recursos en nube y VMs locales"

up: provision-local provision-cloud configure

provision-local:
	@echo ">>> [1/3] Aprovisionando laboratorio local..."
	cd infra/local && vagrant up

provision-cloud:
	@echo ">>> [2/3] Aprovisionando nube pública..."
	cd infra/cloud && tofu init && tofu apply -auto-approve

configure:
	@echo ">>> [3/3] Configurando servicios con Ansible..."
	cd $(ANSIBLE_DIR) && ansible-playbook site.yml --vault-password-file $(VAULT_PASS)

test:
	@echo ">>> Ejecutando pruebas de validación..."
	bash tests/smoke_tests.sh

lint:
	cd $(ANSIBLE_DIR) && ansible-playbook site.yml --syntax-check --vault-password-file $(VAULT_PASS)
	gitleaks detect --source . --verbose

destroy:
	@echo ">>> Destruyendo recursos de nube pública..."
	cd infra/cloud && tofu destroy -auto-approve
	@echo ">>> Destruyendo VMs del laboratorio local..."
	cd infra/local && vagrant destroy -f
