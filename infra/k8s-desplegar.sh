#!/usr/bin/env bash
# Despliega o actualiza SELMAG completo en Kubernetes (k3s) dentro de vm-selmag.
# Lo usa el pipeline selmag-completo y el script de migración 04-kubernetes.sh.
#
# Uso:  bash /opt/selmag/infra/k8s-desplegar.sh <tag_backend> <tag_frontend> <tag_database>
#       (los tags son números de build de Azure DevOps; las imágenes están en
#        Azure Container Registry: selmagclinton.azurecr.io)
set -euo pipefail
cd /opt/selmag
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"

TAG_BACKEND="${1:?Falta el tag del backend}"
TAG_FRONTEND="${2:?Falta el tag del frontend}"
TAG_DATABASE="${3:?Falta el tag de la base de datos}"
ACR=selmagclinton.azurecr.io

# Variables de la base y secreto de sesión (archivo local, no está en GitHub)
grep -q '^JWT_SECRET=' .env || echo "JWT_SECRET=$(openssl rand -hex 32)" >> .env
set -a; . ./.env; set +a

echo "== 1. Credenciales de Azure Container Registry =="
: "${ACR_USUARIO:?Falta ACR_USUARIO en /opt/selmag/.env}"
: "${ACR_CLAVE:?Falta ACR_CLAVE en /opt/selmag/.env}"
echo "Imágenes: $ACR/selmag-backend:$TAG_BACKEND, $ACR/selmag-frontend:$TAG_FRONTEND, $ACR/selmag-database:$TAG_DATABASE"

echo "== 2. Namespace y Secrets =="
kubectl apply -f k8s/00-namespace.yaml
kubectl -n selmag create secret generic selmag-db \
  --from-literal=POSTGRES_DB="$POSTGRES_DB" \
  --from-literal=POSTGRES_USER="$POSTGRES_USER" \
  --from-literal=POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
  --dry-run=client -o yaml | kubectl apply -f -
kubectl -n selmag create secret generic selmag-app \
  --from-literal=JWT_SECRET="$JWT_SECRET" \
  --dry-run=client -o yaml | kubectl apply -f -
# Secret para que Kubernetes descargue las imágenes desde ACR
kubectl -n selmag create secret docker-registry acr-selmag \
  --docker-server="$ACR" --docker-username="$ACR_USUARIO" --docker-password="$ACR_CLAVE" \
  --dry-run=client -o yaml | kubectl apply -f -
# init.sql ahora viaja dentro de la imagen selmag-database: el ConfigMap ya no se usa
kubectl -n selmag delete configmap selmag-initdb --ignore-not-found

echo "== 3. Capa de datos (PostgreSQL) =="
sed "s/__TAG__/$TAG_DATABASE/g" k8s/10-postgres.yaml | kubectl apply -f -
kubectl -n selmag rollout status deployment/db --timeout=300s

echo "== 4. Migraciones de la base de datos (sin borrar datos) =="
for f in database/migraciones/*.sql; do
  [ -e "$f" ] || continue
  echo "Aplicando $(basename "$f")"
  kubectl -n selmag exec -i deploy/db -- \
    sh -c 'psql -q -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1' < "$f"
done

echo "== 5. Capas de negocio y presentación (rolling update) =="
sed "s/__TAG__/$TAG_BACKEND/g"  k8s/20-backend.yaml  | kubectl apply -f -
sed "s/__TAG__/$TAG_FRONTEND/g" k8s/30-frontend.yaml | kubectl apply -f -
kubectl -n selmag rollout status deployment/backend  --timeout=300s
kubectl -n selmag rollout status deployment/frontend --timeout=300s

# Guardar las versiones publicadas
sed -i '/^BACKEND_TAG=/d;/^FRONTEND_TAG=/d;/^DATABASE_TAG=/d' .env
printf 'BACKEND_TAG=%s\nFRONTEND_TAG=%s\nDATABASE_TAG=%s\n' "$TAG_BACKEND" "$TAG_FRONTEND" "$TAG_DATABASE" >> .env

echo "== 6. Estado del clúster =="
kubectl -n selmag get deployments,pods,services -o wide
