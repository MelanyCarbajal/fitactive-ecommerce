# ROADMAP_KIND.md — Bitácora Viva de Despliegue en Kubernetes (Kind) Anti-SPOF

> **Proyecto:** `fitactive-ecommerce`  
> **Objetivo:** Desplegar el stack completo en un clúster local de **Kubernetes (Kind)** con arquitectura orientada a mitigar **Puntos Únicos de Falla (SPOF)** del negocio mediante réplicas, almacenamiento persistente (`PVC`), autoescalado (`HPA`) y gestión segura de credenciales (`Secrets`) hacia **Supabase**.  
> **Estado general:** 🟢 Fase 1 (Dockerización local) completada — Listo para Fase 2 (Clúster Kind)

---

## Protocolo de Colaboración (Aaron vs. Melany)

- **Regla estricta de seguridad:** NUNCA escribir contraseñas, tokens, API keys, secretos ni cadenas de conexión reales (`DATABASE_URL`, `DIRECT_URL`, `MP_ACCESS_TOKEN`, etc.) dentro de este archivo `.md`. Solo registrar nombres de recursos de Kubernetes, URLs locales, comandos y estados.
- **Sincronización obligatoria:** Hacer `git pull` antes de comenzar y `git push` cada vez que se complete y marque un checkbox `[x]` en esta bitácora.

---

## 1. Inventario Técnico y Arquitectura Anti-SPOF en Kind

| Componente | Tecnología / Recurso K8s | Puerto Interno | Estrategia Anti-SPOF en Kind |
| :--- | :--- | :---: | :--- |
| **Frontend (`frontend`)** | React 19 + Vite 8 + Tailwind CSS 4 + Three.js + Nginx (`nginx:stable-alpine`) | `80` | `Deployment` con **`replicas: 2`** (o más), `readinessProbe` HTTP en `/` y `Service` que balancea tráfico entre pods. Usa `nginx.conf.template` con `BACKEND_URL=http://backend-service:4000`. |
| **Backend (`backend`)** | Node.js 20 + Express 4 + Prisma ORM 5 + Mercado Pago SDK v3 | `4000` | `Deployment` con **`replicas: 2`** (o más), `readinessProbe` y `livenessProbe` en `GET /api/health`, más **`HPA`** (HorizontalPodAutoscaler) para escalar ante picos de tráfico. |
| **Almacenamiento (`/app/uploads`)** | `PersistentVolumeClaim` (`PVC`) | N/A | Montado en `/app/uploads` para que las imágenes de productos no se pierdan cuando un Pod se reinicie o sea reemplazado por el controlador de réplicas. |
| **Base de Datos** | **Supabase (PostgreSQL)** externo | `5432` | Conexión gestionada y segura desde el clúster usando un **Kubernetes `Secret`** (`DATABASE_URL` y `DIRECT_URL`), evitando depender de un contenedor de BD efímero en local. |
| **Servicios Externos** | BaaS (`core.geozns.com`), Mercado Pago, Google OAuth | `443` | Consumidos vía HTTPS/WSS usando credenciales inyectadas desde `Secret` / `ConfigMap` (backend) y args de compilación (frontend). |

### Endpoints Activos
- **Docker Compose Local (Validado):**
  - Backend Healthcheck: `http://localhost:4000/api/health` → `HTTP/1.1 200 OK`
  - Frontend + Proxy Nginx: `http://localhost:8080/api/health` → `HTTP/1.1 200 OK`
- **Kubernetes Kind (Pendiente de desplegar):**
  - Frontend (Port-Forward / Ingress): `http://localhost:8080` *(pendiente)*
  - Backend Service interno (DNS K8s): `http://backend-service:4000` *(pendiente)*

---

## 2. Tabla de Variables de Entorno y Mapeo en Kubernetes

### A. Backend (`backend` — Runtime en Pods)

| Variable | Recurso K8s | ¿Es Secreto? | Valor / Uso en Kind |
| :--- | :---: | :---: | :--- |
| `PORT` | `ConfigMap` | No | `4000` |
| `NODE_ENV` | `ConfigMap` | No | `production` |
| `CLIENT_URL` | `ConfigMap` | No | `http://localhost:8080` (URL desde donde el navegador accede al Frontend en Kind). |
| `APP_URL` | `ConfigMap` | No | `http://localhost:8080` |
| `EXTERNAL_BAAS_URL` | `ConfigMap` | No | `https://core.geozns.com` |
| `JWT_APP_ID` | `ConfigMap` | No | `integrador2_web` |
| `PERSONAL_EMAIL_DOMAINS` | `ConfigMap` | No | Dominios permitidos para registro convencional. |
| `SEED_ON_START` | `ConfigMap` | No | `false` (o `true` solo en el primer despliegue si la BD está vacía). |
| `MP_CURRENCY_ID` | `ConfigMap` | No | `PEN` |
| `MP_WEBHOOK_URL` | `ConfigMap` | No | Opcional en local; URL del webhook de Mercado Pago si se expone con túnel. |
| `MP_TEST_BUYER_EMAIL` | `ConfigMap` | No | Opcional para pruebas de compra en Mercado Pago. |
| `DATABASE_URL` | **`Secret`** | **Sí** | Cadena de conexión pooler de **Supabase** (con `?sslmode=require`). |
| `DIRECT_URL` | **`Secret`** | **Sí** | Cadena de conexión directa de **Supabase** para `prisma migrate deploy`. |
| `SUPABASE_URL` | `ConfigMap` / `Secret` | No | URL del proyecto Supabase. |
| `SUPABASE_ANON_KEY` | **`Secret`** | **Sí** | Clave anónima de Supabase. |
| `EXTERNAL_BAAS_API_KEY` | **`Secret`** | **Sí** | API Key del BaaS externo. |
| `ADMIN_EMAIL` / `ADMIN_PASSWORD` | **`Secret`** | **Sí** | Credenciales del usuario administrador para seed. |
| `INVENTORY_EMAIL` / `INVENTORY_PASSWORD` | **`Secret`** | **Sí** | Credenciales del usuario de inventario para seed. |
| `MP_ACCESS_TOKEN` | **`Secret`** | **Sí** | Access token de Mercado Pago. |
| `MP_WEBHOOK_SECRET` | **`Secret`** | **Sí** | Secreto de firma para webhooks de Mercado Pago. |

### B. Frontend (`frontend` — Runtime Nginx + Build-time `VITE_*`)

| Variable | Tipo / Recurso K8s | ¿Es Secreto? | Valor / Uso en Kind |
| :--- | :---: | :---: | :--- |
| `BACKEND_URL` | `ConfigMap` (Runtime Nginx) | No | `http://backend-service:4000` (resuelto por DNS interno de Kubernetes en `nginx.conf.template`). |
| `VITE_GOOGLE_CLIENT_ID` | Build `ARG` | No | ID de cliente OAuth de Google (incrustado en `docker build`). |
| `VITE_BAAS_WS_URL` | Build `ARG` | No | `wss://core.geozns.com/v1/ws` |
| `VITE_JWT_APP_ID` | Build `ARG` | No | `integrador2_web` |
| `VITE_MP_PUBLIC_KEY` | Build `ARG` | No | Clave pública de Mercado Pago. |

---

## 3. Guía para Melany — Qué Documentar en la PPT / Informe

Para sustentar el proyecto desde la perspectiva de **Arquitectura Cloud / Alta Disponibilidad (Anti-SPOF)**, la presentación e informe deben cubrir estos 5 bloques con evidencia real:

1. **Problema de Negocio (SPOFs detectados en despliegue simple):**
   - Un solo contenedor de Frontend o Backend se cae → la tienda queda fuera de línea.
   - Imágenes subidas en disco efímero (`/app/uploads`) → se pierden al reiniciar un contenedor.
   - Sin autoescalado → picos de visitas saturan el único proceso Node.js.
   - Credenciales en texto plano en archivos `.env` → riesgo de exposición.
2. **Solución Implementada en Kubernetes (Kind):**
   - Diagrama de arquitectura mostrando: `Ingress / Port-Forward` → `Service Frontend` → `2+ Pods Frontend (Nginx)` → `Service Backend` → `2+ Pods Backend (Express/Prisma)` → `PVC (/app/uploads)` + `Supabase (PostgreSQL)`.
   - Explicación de **ConfigMaps vs. Secrets** para separar configuración pública de credenciales de Supabase y Mercado Pago.
3. **Evidencia de Alta Disponibilidad (Prueba de Caos / Failover):**
   - Captura de `kubectl get pods` mostrando múltiples réplicas en estado `Running`.
   - Captura eliminando manualmente un pod (`kubectl delete pod <pod-backend>`) mientras se consulta `/api/health`, demostrando que el servicio **no se interrumpe** y Kubernetes levanta un reemplazo automático.
4. **Evidencia de Autoescalado (`HPA`) y Persistencia (`PVC`):**
   - Captura de `kubectl get hpa` y `kubectl describe hpa` mostrando métricas de CPU/uso y rango `minReplicas` / `maxReplicas`.
   - Captura de `kubectl get pvc` en estado `Bound` montado en `/app/uploads`.
5. **Evidencia Funcional del E-commerce:**
   - Captura de la aplicación cargando en el navegador (catálogo, probador 3D, login/checkout) servida desde el clúster Kind.

---

## 4. Checklist por Fases

### Fase 1: Dockerización Local (Completada)
- [x] **1.1** Verificar que existe `.env` en la raíz con la configuración base local.
- [x] **1.2** Construir y levantar el stack local con `docker compose up --build -d` (alineando `@fortawesome/fontawesome-free` a `6.4.0` en `frontend/package.json` para coincidir con `pnpm-lock.yaml`).
- [x] **1.3** Validar `docker compose ps`, confirmar en logs que `prisma migrate deploy` aplicó todas las migraciones y verificar `HTTP/1.1 200 OK` en `http://localhost:4000/api/health`.
- [x] **1.4** Validar el proxy de Nginx en `http://localhost:8080/api/health` devolviendo `HTTP/1.1 200 OK` hacia `backend:4000`.
- [x] **1.5** Convertir `frontend/nginx.conf` en plantilla dinámica `frontend/nginx.conf.template` usando `envsubst` con `${BACKEND_URL}` y `proxy_ssl_server_name on;`.

### Fase 2: Clúster Kind e Infraestructura Base
- [ ] **2.1** Verificar herramientas instaladas en local: `kind`, `kubectl` y `docker`.
- [ ] **2.2** Crear archivo de configuración del clúster (`k8s/kind-config.yaml`) y levantar el clúster (`kind create cluster --name fitactive-cluster --config k8s/kind-config.yaml`).
- [ ] **2.3** Instalar `metrics-server` en Kind (con `--kubelet-insecure-tls`) para habilitar métricas de CPU/memoria requeridas por el `HPA`.
- [ ] **2.4** Construir las imágenes finales (con los `VITE_*` build-args reales si aplica) y cargarlas al nodo de Kind (`kind load docker-image ... --name fitactive-cluster`).

### Fase 3: Manifiestos Kubernetes Anti-SPOF y Secrets de Supabase
- [ ] **3.1** Crear el namespace `fitactive` y aplicar `Secret` (credenciales reales de Supabase, BaaS y Mercado Pago, sin subir valores reales a Git) + `ConfigMap` (`PORT=4000`, `BACKEND_URL=http://backend-service:4000`, `CLIENT_URL`, etc.).
- [ ] **3.2** Crear y aplicar `PersistentVolumeClaim` (`k8s/pvc-uploads.yaml`) para `/app/uploads`.
- [ ] **3.3** Desplegar **Backend** (`k8s/backend-deployment.yaml` y `k8s/backend-service.yaml`) con **`replicas: 2`**, `readinessProbe`/`livenessProbe` en `/api/health`, `resources.requests/limits` y montaje del PVC en `/app/uploads`.
- [ ] **3.4** Crear y aplicar **`HPA`** para el Backend (`k8s/backend-hpa.yaml`, ej. `minReplicas: 2`, `maxReplicas: 5`, umbral CPU 70%).
- [ ] **3.5** Desplegar **Frontend** (`k8s/frontend-deployment.yaml` y `k8s/frontend-service.yaml`) con **`replicas: 2`**, `readinessProbe` en `/` y variable `BACKEND_URL=http://backend-service:4000`.
- [ ] **3.6** Exponer el Frontend localmente vía `kubectl port-forward` o Ingress en `http://localhost:8080`.

### Fase 4: Pruebas Anti-SPOF y Capturas para PPT/Informe
- [ ] **4.1** Verificar `kubectl get all,pvc,hpa -n fitactive` con todos los pods en estado `Running` y `READY 1/1`.
- [ ] **4.2** Probar `curl -i http://localhost:8080/api/health` y navegación completa del e-commerce conectando a Supabase.
- [ ] **4.3** Ejecutar **Prueba de Resiliencia (Failover)**: eliminar un pod del backend (`kubectl delete pod ...`) y demostrar que `/api/health` sigue respondiendo gracias a la segunda réplica y la autorreparación.
- [ ] **4.4** Ejecutar **Prueba de Autoescalado (`HPA`)** o verificar lectura de métricas en `kubectl top pods` / `kubectl get hpa`.
- [ ] **4.5** Entregar capturas y evidencia a Melany siguiendo la Sección 3 (Guía para PPT/Informe).
