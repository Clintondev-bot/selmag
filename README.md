# SELMAG · E-commerce de tableros y materiales eléctricos

Proyecto del curso **Desarrollo y Soporte de Aplicaciones Multiplataforma** (CERTUS).
**Evidencia 3:** distribución lógica de los componentes y despliegue con **Azure DevOps**.

## Componentes y repositorios

La solución tiene **3 componentes de software**, uno por capa, y cada uno vive en su propio repositorio con su propio pipeline. Este repositorio (`selmag`) une las tres capas: define cómo se despliegan juntas y prueba la solución completa.

| Capa | Repositorio | Tecnología | Contenedor | Puerto |
|---|---|---|---|---|
| Presentación | [selmag-frontend](https://github.com/Clintondev-bot/selmag-frontend) | Angular 18 + Nginx 1.27 | Deployment `frontend` (2 réplicas) | 80 (público, LoadBalancer) |
| Negocio | [selmag-backend](https://github.com/Clintondev-bot/selmag-backend) | Node.js 22 + Express 4 | Deployment `backend` (2 réplicas) | 3000 (interno, ClusterIP) |
| Datos | [selmag-database](https://github.com/Clintondev-bot/selmag-database) | PostgreSQL 16 | Deployment `db` + volumen `pgdata` | 5432 (interno, ClusterIP) |
| Infraestructura | **selmag** (este) | Kubernetes (k3s), Bash | — | — |

Las 3 capas corren en **Kubernetes (k3s)**, en el namespace `selmag`. Sus imágenes se guardan en **Azure Container Registry** (`selmagclinton.azurecr.io`): cada pipeline construye la imagen, la sube a ACR con el número de build y Kubernetes la descarga desde ahí. Servidor: **vm-selmag**, máquina virtual de Azure con Ubuntu Server 24.04 LTS, Standard_D2alds_v7 (2 vCPU, 4 GiB de RAM), región East US.

![Diagrama de despliegue](docs/diagrama-despliegue.png)

## Por qué 3 componentes

- **Separación de responsabilidades:** la interfaz, las reglas de negocio y los datos cambian por motivos distintos. Separados, un cambio en la tienda no obliga a tocar la base de datos.
- **Seguridad:** solo Nginx queda expuesto a Internet. La API y PostgreSQL son Services internos (ClusterIP) y las contraseñas están en Secrets de Kubernetes.
- **Despliegue independiente:** cada repositorio tiene su pipeline, así que una corrección en la API se publica sin reconstruir el front-end.
- **Escalabilidad y cero cortes:** la API y la web tienen 2 réplicas; al desplegar, Kubernetes las reemplaza una por una (rolling update), así la tienda nunca se cae.

## Azure DevOps

| Pipeline | Repositorio | Etapas |
|---|---|---|
| selmag-database | selmag-database | Validar `init.sql` en PostgreSQL temporal → Publicar |
| selmag-backend | selmag-backend | Pruebas de integración con PostgreSQL real → Build → Deploy |
| selmag-frontend | selmag-frontend | Build Angular + prueba de humo → Deploy |
| selmag (completo) | selmag | Build de las 3 capas → Deploy en Kubernetes → Prueba de punta a punta |

Todos se ejecutan en un **agente autohospedado** instalado en vm-selmag (pool `selmag-vm`). Cada `git push` a `main` dispara el pipeline del repositorio y despliega en el entorno **produccion**.

## Archivos de este repositorio

| Archivo | Para qué sirve |
|---|---|
| `k8s/` | Manifiestos de Kubernetes: namespace, PostgreSQL, API y web |
| `infra/k8s-desplegar.sh` | Lo usa el pipeline: secrets, migraciones y rolling update |
| `infra/04-kubernetes.sh` | Migración única de Docker Compose a k3s (conserva los datos) |
| `infra/05-volver-a-compose.sh` | Plan B: regresa a Docker Compose con los datos |
| `docker-compose.yml` | Despliegue anterior con Docker Compose (respaldo) |
| `azure-pipelines.yml` | Despliegue completo y prueba de integración de punta a punta |
| `.env.example` | Variables de la base de datos y versión de cada capa |
| `infra/01-crear-vm-azure.sh` | Crea la VM, la IP pública y las reglas NSG |
| `infra/02-instalar-docker.sh` | Instala Docker y Docker Compose en la VM |
| `infra/07-instalar-agente.sh` | Instala el agente de Azure Pipelines como servicio |

## Comandos útiles en la VM

```bash
cd /opt/selmag
kubectl -n selmag get pods,svc            # estado de los pods y services
kubectl -n selmag logs -f deploy/backend  # logs de la API
kubectl -n selmag exec -it deploy/db -- psql -U selmag_app -d selmag   # consola SQL
kubectl -n selmag rollout history deploy/backend   # versiones publicadas
curl http://localhost/api/health     # versión publicada y estado de la base
```
