#!/usr/bin/env bash
# Pasar SELMAG de Docker Compose a Kubernetes (k3s) en vm-selmag, CONSERVANDO LOS DATOS.
# Se ejecuta UNA SOLA VEZ, dentro de la VM:
#   bash /opt/selmag/infra/04-kubernetes.sh
# Para volver a Docker Compose:  bash /opt/selmag/infra/05-volver-a-compose.sh
set -euo pipefail
cd /opt/selmag
set -a; . ./.env; set +a
TAG_BACKEND="${BACKEND_TAG:-latest}"
TAG_FRONTEND="${FRONTEND_TAG:-latest}"
mkdir -p respaldos
RESPALDO="respaldos/compose-$(date +%Y%m%d-%H%M%S).sql"

echo "== 1. Respaldo de la base de datos actual (Docker Compose) =="
if [ -n "$(docker ps -q -f name=^selmag-db$)" ]; then
  docker exec selmag-db pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner > "$RESPALDO"
  echo "Respaldo guardado en /opt/selmag/$RESPALDO ($(wc -l < "$RESPALDO") líneas)"
else
  echo "selmag-db no está corriendo en Docker Compose: no hay datos que copiar"
  RESPALDO=""
fi

echo "== 2. Detener Docker Compose (libera el puerto 80; el volumen pgdata se conserva) =="
docker compose down

echo "== 3. Encender k3s (Kubernetes liviano) usando Docker como motor de contenedores =="
if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_EXEC="--docker --disable traefik --write-kubeconfig-mode 644" sh -
else
  sudo systemctl enable --now k3s
fi
sudo chmod 644 /etc/rancher/k3s/k3s.yaml       # el agente de Azure Pipelines usa kubectl
export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
echo "Esperando a que el nodo esté listo..."
until kubectl get nodes 2>/dev/null | grep -q " Ready"; do sleep 3; done
kubectl get nodes

echo "== 4. Desplegar SELMAG en Kubernetes =="
bash infra/k8s-desplegar.sh "$TAG_BACKEND" "$TAG_FRONTEND" "${DATABASE_TAG:-latest}"

if [ -n "$RESPALDO" ]; then
  echo "== 5. Restaurar los datos en el PostgreSQL de Kubernetes =="
  kubectl -n selmag scale deployment/backend --replicas=0
  kubectl -n selmag exec -i deploy/db -- \
    sh -c 'psql -q -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1' < "$RESPALDO"
  for f in database/migraciones/*.sql; do
    kubectl -n selmag exec -i deploy/db -- \
      sh -c 'psql -q -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1' < "$f"
  done
  kubectl -n selmag scale deployment/backend --replicas=2
  kubectl -n selmag rollout status deployment/backend --timeout=300s
  echo "SELECT 'Pedidos: ' || COUNT(*) FROM pedidos UNION ALL SELECT 'Usuarios: ' || COUNT(*) FROM clientes;" | \
    kubectl -n selmag exec -i deploy/db -- sh -c 'psql -t -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
fi

echo "== 6. Prueba =="
for i in $(seq 1 20); do curl -fs http://localhost/api/health && break; sleep 3; done; echo
kubectl -n selmag get pods -o wide
echo
echo "Listo: SELMAG corre en Kubernetes. Ahora ejecuta el pipeline selmag-completo en Azure DevOps."
