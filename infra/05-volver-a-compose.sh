#!/usr/bin/env bash
# PLAN B: detener Kubernetes (k3s) y volver a publicar SELMAG con Docker Compose,
# copiando los datos actuales de la base.
# Ejecutar DENTRO de la VM:  bash /opt/selmag/infra/05-volver-a-compose.sh
# Ojo: los pipelines actuales despliegan con kubectl; con Compose hay que usar
# las versiones anteriores de los azure-pipelines.yml.
set -euo pipefail
cd /opt/selmag
set -a; . ./.env; set +a
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
mkdir -p respaldos
RESPALDO="respaldos/k8s-$(date +%Y%m%d-%H%M%S).sql"

echo "== 1. Respaldo de la base de Kubernetes =="
kubectl -n selmag exec deploy/db -- \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner' > "$RESPALDO"
echo "Respaldo: /opt/selmag/$RESPALDO"

echo "== 2. Detener k3s (los recursos quedan guardados para volver a Kubernetes) =="
sudo systemctl disable --now k3s
sudo /usr/local/bin/k3s-killall.sh >/dev/null 2>&1 || true
sudo systemctl restart docker

echo "== 3. Levantar Docker Compose y restaurar los datos =="
docker compose up -d
until docker exec selmag-db pg_isready -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" >/dev/null 2>&1; do sleep 2; done
docker exec -i selmag-db psql -q -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 < "$RESPALDO"
docker compose restart backend
docker compose ps
sleep 5
curl -s http://localhost/api/health; echo
