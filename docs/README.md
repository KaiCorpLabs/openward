# Documentación

## Vigentes

| Documento | Contenido |
|---|---|
| [Vigía en escritorio](plan/vigia-escritorio.md) | Rediseño de Vaelik, cambios de Q6, hallazgos reproducidos y criterios de revisión |
| [Validación de Vigía](plan/vigia-validacion.md) | Copia local, prueba de SSH y SFTP, mediciones, auditoría y comprobaciones de lanzamiento pendientes |
| [plan/estado.md](plan/estado.md) | Estado actual, PR, beta y backlog con hitos/issues y puertas comprobables |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Arquitectura, stack, fases y riesgos |
| [THREAT_MODEL.md](THREAT_MODEL.md) | Modelo de amenazas: qué se protege, de quién, lo que hay en el disco, las garantías de la v0.4 y lo que queda fuera (D0; sus decisiones, aceptadas) |
| [spec/](../spec/README.md) | Formatos del vault, claves, copias y recuperación |
| [adr/](adr/) | Decisiones de arquitectura e historial (ADR-001 a ADR-011); [ADR-010 vigente](adr/ADR-010-monorepo-go-supabase.md): monorepo, Go mínimo, Supabase gestionado y precio/trial confirmados; [ADR-011](adr/ADR-011-nombre-y-marca.md): el nombre Vaelik, la marca Hesperia Labs y qué queda sin decidir de las licencias |
| [dev/avisos-de-vulnerabilidades.md](dev/avisos-de-vulnerabilidades.md) | Qué hacer si se aprovecha un fallo o se altera una versión publicada: a quién avisar, en qué plazos (CRA, art. 14), plantillas y ensayo de 15 minutos |
| [plan/community.md](plan/community.md) | Etapas de la Community y de la beta de pago. Distingue el cliente integrado de las pruebas locales y del servicio alojado. |
| [plan/lanzamiento.md](plan/lanzamiento.md) | Requisitos de seguridad, móvil, cobro, operación y distribución antes de lanzar la beta de pago. |
| [plan/movil.md](plan/movil.md) | Android e iOS (#68): la misma app y el mismo núcleo, qué hay, paridad con el escritorio, cómo se prueba, limitaciones y lo que hay que revisar antes de publicar |
| [plan/auditoria-0.4.md](plan/auditoria-0.4.md) | Auditoría de la 0.4.0-beta.4: 378 hallazgos (14 altos) y plan de remediación Q0–Q7, con Q0 y Q1 hechos en la 0.4.0-beta.5, Q2 en la 0.4.0-beta.6, Q3 en la 0.4.0-beta.7, Q4 en la 0.4.0-beta.8, Q5 en la 0.4.0-beta.9 y Q6 integrado, sin publicar; las fichas, en [plan/auditoria-0.4-hallazgos.md](plan/auditoria-0.4-hallazgos.md) |
| [plan/v0.4.md](plan/v0.4.md) | Cifrado opcional, recuperación, desbloqueo y copias del vault. |
| [notas/v0.5.md](notas/v0.5.md) | La primera versión con el nombre Vaelik, 0.5.0-beta.1, build 41, y cómo pasar a ella los datos de la 0.4. |
| [plan/prueba-v0.5.md](plan/prueba-v0.5.md) | Pruebas del paso de la 0.4 a Vaelik y de la app nueva en cada sistema. |
| [plan/prueba-v0.4.md](plan/prueba-v0.4.md) | Pruebas de migración, recuperación y autenticación física. |

## Evidencia

| Documento | Contenido |
|---|---|
| [evidence/v0.4-beta1.md](evidence/v0.4-beta1.md) | Medidas de la candidata 0.4.0-beta.1 en un equipo, y sus límites |
| [evidence/kdf-calibration-v0.4.md](evidence/kdf-calibration-v0.4.md) | Calibración de Argon2id: la de noviembre y la de Q2, que sube la memoria antes que las pasadas |

## Spikes

| Documento | Contenido |
|---|---|
| [spikes/S1-terminal.md](spikes/S1-terminal.md) | Plan, método y medidas del spike del motor de terminal |
| [spikes/S1-terminal-resultados.md](spikes/S1-terminal-resultados.md) | Resultados y decisión del motor de terminal (ADR-002) |
| [spikes/S2-ssh.md](spikes/S2-ssh.md) | Plan y resultados del spike de SSH con `russh` |
| [spikes/S4-sync.md](spikes/S4-sync.md) | Primera parte del spike de sync: el sobre `v: 1` y el merge por relojes de campo |
| [spikes/S6-hpke.md](spikes/S6-hpke.md) | Plan y resultados del spike del envoltorio de claves (HPKE con X-Wing) |

## Históricos

Planes, guías y notas de versiones anteriores. Cuentan lo que se decidió y se hizo entonces; el estado de hoy está en [plan/estado.md](plan/estado.md).

| Documento | Contenido |
|---|---|
| [plan/alfa-escritorio.md](plan/alfa-escritorio.md) | Alfa de escritorio (v0.1): alcance, decisiones e hitos A0–A6 |
| [plan/alfa-prueba.md](plan/alfa-prueba.md) | Guía para la semana de uso de la alfa |
| [plan/v0.2.md](plan/v0.2.md) | v0.2: diseño, SFTP, túneles, paneles, identidades, snippets e importadores |
| [plan/prueba-v0.2.md](plan/prueba-v0.2.md) | Guía de las dos semanas de prueba de la v0.2 |
| [notas/v0.2.md](notas/v0.2.md) | Notas de la versión 0.2 |
| [plan/v0.3.md](plan/v0.3.md) | v0.3: keychain, paleta e historial, espacios de trabajo e importador de CSV |
| [plan/prueba-v0.3.md](plan/prueba-v0.3.md) | Guía de prueba de la v0.3 |
| [notas/v0.3.md](notas/v0.3.md) | Notas de la versión 0.3 |
| [plan/foco-y-pulido.md](plan/foco-y-pulido.md) | Foco y pulido: barra plegable, ⌘K, latencia y pulido (0.3.0-beta.3); editor e inicio (0.3.0-beta.4); entorno, sistema y favoritos (v0.3.1) |
| [plan/temas.md](plan/temas.md) | Las siete familias de temas (Monitor, Berenjena, Búnker, Marino, Catppuccin, Dracula y Tokyo Night), hechas en 0.3.1-beta.5 |
| [plan/registros.md](plan/registros.md) | Registros de sesión: lo que se vio en cada sesión, para buscarlo, volver a verlo y exportarlo (maquetas aprobadas, hitos L1–L4) |
| [plan/auditoria-0.3.md](plan/auditoria-0.3.md) | Auditoría histórica de la 0.3.1: 128 entradas, seguimiento R0–R6 y mediciones; consultar el detalle de cada hito, no sus totales iniciales como deuda actual |
| [plan/seguridad-0.3.3.md](plan/seguridad-0.3.3.md) | 63 fichas históricas y seguimientos S0/S1/S2 con pruebas, PR, CI y límites; los casos pendientes conservan su evidencia solicitada |
| [notas/v0.4.md](notas/v0.4.md) | Cambios de las betas 0.4, las últimas con el nombre anterior. |

Las especificaciones que faltan por escribir están en [spec/](../spec/README.md).
