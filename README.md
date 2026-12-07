# SELMAG · E-commerce de tableros y materiales eléctricos

Proyecto del curso **Desarrollo y Soporte de Aplicaciones Multiplataforma** (CERTUS).
**Evidencia 3:** distribución lógica de los componentes y despliegue con **Azure DevOps**.

## Componentes y repositorios

La solución tiene **3 componentes de software**, uno por capa, y cada uno vive en su propio repositorio con su propio pipeline. Este repositorio (`selmag`) une las tres capas: define cómo se despliegan juntas y prueba la solución completa.

| Capa | Repositorio | Tecnología | Contenedor | Puerto |
|---|---|---|---|---|
| Presentación | [selmag-frontend](https://github.com/Clintondev-bot/selmag-frontend) | Angular 18 + Nginx 1.27 | `selmag-web` | 80 (público) |
| Negocio | [selmag-backend](https://github.com/Clintondev-bot/selmag-backend) | Node.js 22 + Express 4 | `selmag-api` | 3000 (red interna) |
| Datos | [selmag-database](https://github.com/Clintondev-bot/selmag-database) | PostgreSQL 16 | `selmag-db` | 5432 (red interna) |
| Infraestructura | **selmag** (este) | Docker Compose, Bash, k3s | — | — |

Servidor: **vm-selmag**, máquina virtual de Azure con Ubuntu Server 24.04 LTS, Standard_D2alds_v7 (2 vCPU, 4 GiB de RAM), región East US.

![Diagrama de despliegue](docs/diagrama-despliegue.png)

## Por qué 3 componentes

- **Separación de responsabilidades:** la interfaz, las reglas de negocio y los datos cambian por motivos distintos. Separados, un cambio en la tienda no obliga a tocar la base de datos.
- **Seguridad:** solo Nginx queda expuesto a Internet. La API y PostgreSQL solo se ven dentro de la red `selmag-net`.
- **Despliegue independiente:** cada repositorio tiene su pipeline, así que una corrección en la API se publica sin reconstruir el front-end.
- **Escalabilidad:** la API no guarda estado, así que puede tener varias réplicas (ver `k8s/20-backend.yaml`).

## Azure DevOps

| Pipeline | Repositorio | Etapas |
|---|---|---|
| selmag-database | selmag-database | Validar `init.sql` en PostgreSQL temporal → Publicar |
| selmag-backend | selmag-backend | Pruebas de integración con PostgreSQL real → Build → Deploy |
| selmag-frontend | selmag-frontend | Build Angular + prueba de humo → Deploy |
| selmag (completo) | selmag | Build de las 3 capas → Deploy → Prueba de punta a punta |

Todos se ejecutan en un **agente autohospedado** instalado en vm-selmag (pool `selmag-vm`). Cada `git push` a `main` dispara el pipeline del repositorio y despliega en el entorno **produccion**.

## Archivos de este repositorio

| Archivo | Para qué sirve |
|---|---|
| `docker-compose.yml` | Las 3 capas, la red interna `selmag-net` y el volumen `pgdata` |
| `azure-pipelines.yml` | Despliegue completo y prueba de integración de punta a punta |
| `.env.example` | Variables de la base de datos y versión de cada capa |
| `infra/01-crear-vm-azure.sh` | Crea la VM, la IP pública y las reglas NSG |
| `infra/02-instalar-docker.sh` | Instala Docker y Docker Compose en la VM |
| `infra/07-instalar-agente.sh` | Instala el agente de Azure Pipelines como servicio |
| `infra/04-kubernetes.sh` / `05-volver-a-compose.sh` | Alternativa con Kubernetes (k3s) |
| `k8s/` | Manifiestos de Kubernetes de las 3 capas |

## Comandos útiles en la VM

```bash
cd /opt/selmag
docker compose ps                    # estado de los contenedores
docker compose logs -f backend       # logs de la API
docker exec -it selmag-db psql -U selmag_app -d selmag   # consola SQL
curl http://localhost/api/health     # versión publicada y estado de la base
```
