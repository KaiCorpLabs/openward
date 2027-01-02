# ADR-010 — Monorepo, Go mínimo y Supabase gestionado

- **Estado:** decisiones del propietario confirmadas el 2026-11-13; reconciliadas el 2026-11-14. Este ADR documenta esas decisiones, no aprueba la API ni declara completa su implementación.
- **Alcance:** reparto de responsabilidades, repositorio, servicio alojado y modelo comercial de la beta.
- **Seguimiento:** [#62](https://github.com/hesperialabs/vaelik/issues/62), [#39](https://github.com/hesperialabs/vaelik/issues/39) y [plan maestro #67](https://github.com/hesperialabs/vaelik/issues/67).

## Contexto

El producto tiene una identidad propia. El 2 de enero de 2027 se confirmó que Vaelik se lanza con Supabase Auth y datos gestionados bajo control de Hesperia Labs. Los proyectos piloto anteriores quedan fuera de la implementación. La decisión delimita el servicio y las pruebas que faltan.

## Decisión

1. **Un solo repositorio para Vaelik.** Incluye la aplicación Flutter para escritorio, Android e iOS, el núcleo Rust y el servicio en Go.
2. **Cuenta de Vaelik con Supabase Auth.** Usar un proyecto dedicado a Vaelik y gestionado por Hesperia Labs. Registro, inicio de sesión, verificación, recuperación de la cuenta y cierre de sesión dependen de este proyecto. Quedan excluidos el acceso federado con productos anteriores, la importación de sus usuarios y la reutilización de su código de cuenta, sesiones, claves, dominios, configuraciones o servidores. Los ensayos locales desechables se mantienen separados de producción.
3. **Go gestiona la autorización de dispositivos y de Sync.** Comprueba las sesiones y los permisos del plan, transmite datos y recibe webhooks. Supabase gestiona la autenticación y la persistencia. Las tareas #62, #39 y #65 concretan la API, las direcciones de retorno y su autorización.
4. **Edge Functions es alternativa secundaria** para piezas acotadas; Go es el camino principal. No se mantienen dos implementaciones paralelas por defecto.
5. **El servicio Go de Vaelik sigue pendiente de despliegue.** La tarea #40 incluye la topología, la capacidad, la gestión de secretos, las copias de seguridad y los requisitos para abrirlo al público.
6. **Community completa en local y sin cuenta.** Toda la sync es de pago y alojada, sin almacenamiento propio ni servidor autoalojable. Precio **4,99 €/mes o 49 €/año**, prueba de **14 días sin tarjeta**. Inicio del trial, impuestos, vendedor, mercados, retención/gracia y rutas de tienda siguen pendientes.
7. **Objetivo de #67: beta con pago activo desde la salida**, cuando estén cerradas todas las puertas. Móvil forma parte del producto y de esa aceptación. La antigua secuencia escritorio → móvil → cobro es historia; no se deduce de ella una publicación ni una fecha.

## Cuenta de Vaelik · Decisión del 2 de enero de 2027

- La app presenta **Crear cuenta** e **Iniciar sesión** al elegir Sync. **Usar en local** sigue disponible sin red y sin alta.
- La consola, los correos de verificación y recuperación, las direcciones de retorno y los enlaces de soporte pertenecen a Vaelik. Antes de conectar la app, comprobar el control del proyecto de Supabase, su dominio de correo y los destinos de retorno. La documentación de pruebas antiguas carece de valor como acreditación de ese control.
- Una recuperación de cuenta restaura el acceso a la identidad. La autorización del equipo, la recuperación del vault y el plan de Sync tienen estados y requisitos propios.
- El rediseño de escritorio puede representar estos estados con datos locales de prueba. El alta en el servicio se habilitará cuando se validen los recorridos con el proyecto de Vaelik y las tareas #39, #62, #64 y #65.

## Límites de seguridad y publicación

- Cuenta, autorización/posesión del dispositivo, descifrado y pago son autoridades distintas. Login o recuperación por correo no descifran el vault ni admiten por sí solos otro equipo.
- El paquete remoto OWRP actual necesita contraseña maestra+kit; una copia local `.owvault` puede recuperarse con kit. El kit no contiene una copia de los datos ni recupera claves de hardware. No se promete recuperación remota solo con kit sin decisión y prueba.
- Hay que probar el cierre de sesión y la revocación en el servicio alojado mientras el JWT sigue vigente. Retirar el acceso a la API deja en el dispositivo las claves ya entregadas. Quedan pendientes las pruebas de posesión, generaciones y exclusión criptográfica. La API permanece cerrada (`design_pending`).
- El esquema y el helper privados aplicados en Supabase no acreditan onboarding, aislamiento A/B completo, operación ni seguridad del sistema integrado. [Estado por nivel de evidencia](../plan/estado.md).
- El monorepo no decide automáticamente licencia, visibilidad ni publicación del servidor. [LICENSE](../../LICENSE) sigue vigente; revisar su conciliación con los componentes antes de publicar código. Este ADR no cambia licencias ni publica el trabajo local.

## Relación con el historial

Complementa el reparto Rust/Flutter/Go de [ADR-001](ADR-001-rust-core-flutter-go.md). Sustituye los requisitos de repositorio separado, identidad previa y despliegue doméstico del plan Community, y las partes incompatibles de [ADR-006](ADR-006-servidor-open-core.md) y [ADR-007](ADR-007-licencias-y-contribuciones.md). Sus revisiones anteriores se conservan como historia, sin reactivar un servidor autoalojable, AGPL ni una licencia nueva por esta reconciliación.

## Validación pendiente

- #62: contrato/fixtures versionados, callbacks por plataforma, posesión, enrolamiento y recuperación resueltos.
- #38/#39/#64: integrar el trabajo local sobre main actual, CI de la revisión exacta y recorrido real de cuenta/sync entre dispositivos.
- #65: logout/revocación alojados, aislamiento, exclusión criptográfica, revisión externa y auditoría con retest antes de cobrar.
- #63: checkout y ciclo de suscripción reales; #40: runtime, restauración y operación; #41/#68: firma, instalación y disponibilidad móvil.
- #33/#37/#42/#66: hardware, uso prolongado, recuperación personal, presentación/legal y go/no-go explícito. Documentar decisiones no cierra estos issues.
