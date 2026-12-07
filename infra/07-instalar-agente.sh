#!/usr/bin/env bash
# EVIDENCIA 3 - Instalar el agente autohospedado de Azure Pipelines en vm-selmag.
#
# Ejecutar DENTRO de la VM (por SSH), una sola vez:
#   bash 07-instalar-agente.sh https://dev.azure.com/<tu-organizacion> <PAT>
#
# Antes, en Azure DevOps:
#   1. Organization settings > Agent pools > Add pool > Self-hosted > nombre: selmag-vm
#   2. User settings > Personal access tokens > New token
#      Scope: Agent Pools (Read & manage). Copia el token (PAT).
#
# Por qué un agente propio: Azure DevOps regala 1 job autohospedado con minutos
# ilimitados, y como el agente vive en la VM, los pipelines construyen y
# publican los contenedores directamente aquí (no hace falta un registro de
# imágenes de pago).
set -e

URL_ORG="$1"
PAT="$2"
POOL="selmag-vm"
AGENTE="vm-selmag"
DESTINO=/opt/selmag

if [ -z "$URL_ORG" ] || [ -z "$PAT" ]; then
  echo "Uso: bash 07-instalar-agente.sh https://dev.azure.com/<organizacion> <PAT>"; exit 1
fi

echo "== 1. Carpeta de despliegue $DESTINO =="
sudo mkdir -p $DESTINO/database
sudo chown -R "$USER:$USER" $DESTINO
if [ ! -f $DESTINO/.env ]; then
  if [ -f ~/selmag/.env ]; then
    # Reutiliza la contraseña actual: la base existente ya fue creada con ella
    grep '^POSTGRES_' ~/selmag/.env > $DESTINO/.env
    echo "Se copió la configuración de ~/selmag/.env"
  else
    read -rsp "Contraseña para PostgreSQL: " CLAVE; echo
    printf 'POSTGRES_DB=selmag\nPOSTGRES_USER=selmag_app\nPOSTGRES_PASSWORD=%s\n' "$CLAVE" > $DESTINO/.env
  fi
  printf 'BACKEND_TAG=latest\nFRONTEND_TAG=latest\n' >> $DESTINO/.env
  chmod 600 $DESTINO/.env
fi

echo "== 2. Descargar el agente de Azure Pipelines =="
VERSION=$(curl -fsSL https://api.github.com/repos/microsoft/azure-pipelines-agent/releases/latest \
          | grep -m1 '"tag_name"' | sed -E 's/.*"v([^"]+)".*/\1/')
echo "Versión del agente: $VERSION"
mkdir -p ~/azagent && cd ~/azagent
if [ ! -f ./config.sh ]; then
  curl -fsSLo agente.tar.gz "https://download.agent.dev.azure.com/agent/${VERSION}/vsts-agent-linux-x64-${VERSION}.tar.gz"
  tar xzf agente.tar.gz && rm agente.tar.gz
fi

echo "== 3. Registrar el agente en el pool $POOL =="
./config.sh --unattended \
  --url "$URL_ORG" --auth pat --token "$PAT" \
  --pool "$POOL" --agent "$AGENTE" \
  --work _work --replace --acceptTeeEula

echo "== 4. Instalarlo como servicio (arranca solo con la VM) =="
sudo ./svc.sh install "$USER"
sudo ./svc.sh start

echo "== 5. Limpieza semanal de imágenes viejas (cuida el disco de 30 GiB) =="
( crontab -l 2>/dev/null | grep -v 'docker image prune'; \
  echo '0 3 * * 0 docker image prune -af --filter "until=168h" >/dev/null 2>&1' ) | crontab -

sudo ./svc.sh status | head -5
echo
echo "Listo. En Azure DevOps > Agent pools > $POOL debe aparecer '$AGENTE' en línea (Online)."
echo "Siguiente paso: ejecutar el pipeline del repositorio selmag (despliegue completo)."
