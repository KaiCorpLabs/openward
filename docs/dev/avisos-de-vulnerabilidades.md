# Avisos de vulnerabilidades e incidentes graves

Qué hacer, sin pagar nada, cuando alguien aprovecha un fallo de Vaelik o altera lo que publicamos. Cubre el artículo 14 del [Reglamento de Ciberresiliencia](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=CELEX:02024R2847-20241120) (UE) 2024/2847, el CRA, que se aplica **desde el 11 de septiembre de 2026**, también a productos ya publicados (arts. 69.3 y 71.2).

Fuentes comprobadas el 24 de diciembre de 2026 ([lista](#fuentes)). No es asesoramiento jurídico. Lo que no lleva marca está en la fuente que se cita; **Interpretación** señala una lectura nuestra de una norma o de un campo.

Vaelik sigue este procedimiento también en la beta pública.

## Si está pasando ahora

1. **Apunta la hora, en UTC**, y abre un [registro](#registro-del-caso). Guarda las pruebas (mensajes, registros, archivos y sus huellas) antes de cambiar nada.
2. **Corta el daño.** Si puede haber algo alterado, retira las descargas ([cómo](#publicar-la-corrección)), cierra las sesiones de GitHub y cambia las credenciales de publicación.
3. **Decide si hay que avisar** con [la tabla](#qué-obliga-a-avisar), en horas y no en días. Apunta la hora en que tienes un «grado razonable de certeza»: ahí empieza el reloj.
4. **Antes de 24 horas**, envía la [alerta temprana](#alerta-temprana-24-horas) por la [plataforma de ENISA](https://portal.cra-srp.enisa.europa.eu/), con lo que sepas.
5. **Avisa a los usuarios** en cuanto puedan hacer algo para protegerse, [aunque no haya corrección](#avisar-a-los-usuarios).
6. **Antes de 72 horas**, contadas desde la misma hora del paso 3, envía la [notificación](#notificación-72-horas).
7. **Publica la beta corregida** y actualiza el aviso.
8. **Envía el [informe final](#informe-final)** y apunta qué cambiar para que no se repita.

¿Dudas sobre si toca avisar? Escribe a `cra@incibe-cert.es`, pero **la consulta no para el reloj**.

## Qué obliga a avisar

Solo dos cosas (art. 14.1 y 14.3):

- **Vulnerabilidad aprovechada activamente** (*Actively Exploited Vulnerability*, AEV): hay pruebas fiables de que alguien malintencionado ha usado un fallo del producto en un sistema sin permiso de su dueño (art. 3.42).
- **Incidente grave** (*Severe Incident*): un incidente que afecta, o puede afectar, a la capacidad de Vaelik para proteger datos o funciones importantes, o que ha llevado, o puede llevar, código malicioso al producto o a los equipos de sus usuarios (art. 14.5).

La tabla aplica a Vaelik los criterios de la guía de INCIBE-CERT (**Interpretación**):

| Qué ha pasado | ¿Se avisa? |
|---|---|
| Alguien ha usado un fallo de Vaelik para leer el vault de otra persona o entrar en su equipo, y hay registros que lo muestran | **Sí: AEV** |
| Lo mismo, a través de un fallo en una dependencia que Vaelik incluye | **Sí: AEV**. Avisa también a quien la mantiene |
| Alguien ha entrado en la cuenta de GitHub, en la CI, en el tap de Homebrew o en las credenciales de publicación | **Sí: incidente grave**, aunque aún no haya un paquete alterado: basta con que pueda llegar a haberlo |
| Un paquete publicado no coincide con su huella y no hay explicación inocente | **Sí: incidente grave** |
| Se pierde o roban un equipo con acceso para publicar | **Sí: incidente grave**, salvo que puedas descartar que se haya usado ese acceso |
| Una versión nuestra destruye o expone vaults, sin atacante | **Consulta a INCIBE-CERT**: puede ser un incidente grave, que no exige mala intención |
| Un investigador informa de un fallo, incluso con prueba de concepto, y no hay indicios de ataque | No. Sigue [SECURITY.md](../../SECURITY.md) |
| Se publica un CVE, o llega una alerta de Dependabot, sobre una dependencia | No, si el código vulnerable no es alcanzable en Vaelik o nadie lo ha aprovechado en él. Apunta por qué |
| Entran en el servidor de un usuario con una contraseña robada por otra vía | No |

Si un mismo ataque es las dos cosas (un fallo aprovechado **y** nuestra publicación comprometida), son dos notificaciones, cada una con sus plazos. La plataforma [no admite todavía avisos voluntarios](https://www.enisa.europa.eu/topics/product-security/single-reporting-platform-srp/frequently-asked-questions): lo que no es obligatorio no se envía por ella.

## Plazos

El reloj empieza cuando, tras una evaluación inicial **inmediata**, tienes un grado razonable de certeza (guía de la Comisión, punto 213). No hace falta certeza absoluta, y alargar la evaluación no da más tiempo. Cuentan las noches, los fines de semana y los festivos (Reglamento 1182/71, art. 3).

| Envío | AEV | Incidente grave |
|---|---|---|
| Alerta temprana | 24 h desde que lo sabes | 24 h desde que lo sabes |
| Notificación | 72 h desde que lo sabes | 72 h desde que lo sabes |
| Informe final | 14 días desde que hay corrección **o medida paliativa** | 1 mes desde que **enviaste** la notificación de 72 h |

- Son máximos: la norma pide avisar «sin demora indebida».
- **No te fíes del contador de la plataforma**: cuenta las 72 horas a partir del envío de la alerta y no muestra el plazo final de las AEV. Calcúlalos tú; en macOS:

  ```bash
  for h in 24 72; do date -u -j -v+${h}H -f '%Y-%m-%dT%H:%M' '2026-12-24T09:00' "+$h h: %F %R UTC"; done
  ```

- Una medida paliativa es una que reduce el riesgo de verdad, como desactivar una función. Si la publicas antes que la corrección, los 14 días corren desde ella. Un aviso meramente informativo no cuenta.
- Si falta un dato, envía a tiempo y di qué es provisional. INCIBE-CERT puede pedir un informe intermedio (art. 14.6).

**Multas.** El máximo por incumplir el artículo 14 es de 15 millones de euros o el 2,5 % de la facturación (art. 64.2). Las microempresas y pequeñas empresas no pueden ser multadas por pasarse de las **24 horas** (art. 64.10.a, según la [corrección de errores de 2025](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=OJ:L_202590555)), pero la obligación sigue ahí y la excepción no cubre las 72 horas, el informe final ni el aviso a los usuarios.

## Quién avisa

El **fabricante**: la persona física o jurídica que desarrolla el producto y lo comercializa con su nombre o marca, también gratis (art. 3.13). En Vaelik avisa su propietario. En la plataforma figura como *Primary Assigned Representative*. Quien informa del fallo o colabora en el código no tiene que notificar.

## Dónde se envía

En la **[plataforma única de notificación](https://portal.cra-srp.enisa.europa.eu/)** (*Single Reporting Platform*, SRP), con **CSIRT Spain**, que es INCIBE-CERT. Una sola notificación llega a la vez a INCIBE-CERT y a ENISA. Corresponde España porque aquí se toman las decisiones de seguridad del producto (art. 14.7); con otro CSIRT, la notificación puede quedar invalidada.

- Es gratis, solo web y en inglés. Se puede escribir en español, pero INCIBE-CERT recomienda el inglés si el producto está en otros países.
- **Un borrador no es un envío.** Comprueba que aparece como enviada y guarda el identificador, la fecha y una captura.
- Se puede actualizar hasta enviar el informe final; después queda bloqueada, y lo nuevo va por correo a INCIBE-CERT con el identificador.
- **Si la plataforma está caída**, escribe a `cra@incibe-cert.es`, guarda la prueba de la caída y notifica en cuanto vuelva.
- Si avisaste por error, pide a INCIBE-CERT que cierre la notificación.

| Para | Contacto |
|---|---|
| Dudas sobre si avisar, y verificación de la cuenta | `cra@incibe-cert.es` |
| Problemas con la plataforma | `cra-srp-helpdesk@enisa.europa.eu` |
| Ayuda técnica con un incidente | `incidencias@incibe-cert.es` |
| Pedir un CVE (no sustituye a notificar) | `cve-coordination@incibe.es`, o el botón del aviso de GitHub |

## Qué dejar preparado

Es gratis y se hace una vez:

- [ ] **Cuenta de [EU Login](https://ecas.ec.europa.eu/cas/login) con doble factor**, y sus métodos de recuperación guardados fuera del equipo. **Ojo con el correo:** la guía de INCIBE-CERT dice que no se admiten altas con direcciones gratuitas o personales (Gmail, Outlook…), y la plataforma toma el correo de EU Login sin dejar cambiarlo. Usa uno de un dominio propio o pregunta antes a `cra@incibe-cert.es`. ENISA no menciona ese límite en su manual ni en sus preguntas frecuentes.
- [ ] **No te registres aún en la plataforma.** ENISA pide hacerlo cuando haya algo que notificar: con EU Login lleva unos minutos, y se puede enviar con la verificación pendiente. Entonces: *I am an Assigned Representative* → *CSIRT Spain* → EU Login → condiciones → datos del fabricante. Después, pide la verificación a INCIBE-CERT.
- [ ] **Avisos de GitHub que lleguen al móvil** para los reportes privados y las alertas de seguridad de este repositorio.
- [ ] **Una carpeta privada**, fuera de cualquier repositorio público, con copia de esta página y de las plantillas: tiene que servir aunque GitHub no esté disponible o la cuenta esté tomada.
- [ ] **Códigos de recuperación de GitHub** fuera del equipo, y la lista de credenciales que habría que cambiar.
- [ ] **El `SHA256SUMS` de cada versión publicada**, copiado a esa carpeta. El [estado del proyecto](../plan/estado.md) solo recoge la huella del DMG, y los paquetes de la CI caducan a los 14 días.
- [ ] **El [ensayo](#ensayo-de-15-minutos)**, hecho una vez.

## Plantillas

Los nombres en inglés son los campos del formulario ([glosario de ENISA](https://www.enisa.europa.eu/topics/product-security/single-reporting-platform-srp/cra-srp-glossary2), v1.8). Rellena los `[corchetes]` y separa lo comprobado de lo que supones. No pongas datos personales de usuarios, secretos ni detalles que ayuden a repetir el ataque si no hacen falta.

### Registro del caso

En la carpeta privada, nunca en este repositorio.

```text
Caso:                       [AAAA-MM-DD, nombre corto]
Primer aviso (UTC):         [fecha y hora] · por dónde: [reporte, correo, hallazgo propio]
Qué se comprobó:            [pruebas, versiones, huellas]
Certeza razonable (UTC):    [fecha y hora] · por qué: [...]
Decisión:                   [AEV / incidente grave / las dos / no se avisa] · por qué: [...]
Límite 24 h (UTC):          [...]   Enviada: [...]   Identificador: [...]
Límite 72 h (UTC):          [...]   Enviada: [...]
Medida disponible (UTC):    [...]   (AEV: + 14 días)
Límite informe final (UTC): [...]   Enviado: [...]
Usuarios avisados (UTC):    [...]   Dónde: [...]
Pendiente:                  [...]
```

Si decides **no** avisar, guarda igualmente el motivo y revísalo si aparecen datos nuevos.

En las plantillas, nombra cada versión como se publicó: OpenWard hasta la 0.4.0-beta.10, y Vaelik después.

### Alerta temprana (24 horas)

```text
Notification type:   Actively Exploited Vulnerability | Severe Incident
Title:               [Active exploitation of | Security incident affecting] Vaelik [version]
Summary:             On [date, UTC] we learned that [what happened, one or two sentences].
                     Affected: Vaelik [versions] on [macOS / Windows / Linux].
                     Known impact: [...]. Mitigation status: [none yet / in progress / available].
                     This is preliminary; [what is unknown] is still under investigation.
Member States:       [todos los Estados miembros: ver nota]
Product Name:        [Vaelik | OpenWard hasta la 0.4.0-beta.10]
Product Version:     [versiones exactas, por ejemplo 0.4.0-beta.5 to 0.4.0-beta.6]
Date/time you became aware:  [la hora de «certeza razonable» del registro]

Solo incidente grave:
Suspected of unlawful or malicious acts:  Yes | Unknown | No
  [con Yes, obligatorio: why we suspect it, one sentence]
```

- *Member States*: Vaelik se descarga de una página pública desde cualquier país y no sabemos dónde se usa. Marca todos y explícalo en *AR Note* (**Interpretación**).
- *Product Type* es opcional: puede quedar vacío.
- Si algo no debe circular todavía, dilo en *Considered sensitivity of information*: qué dato y qué pasaría si se difunde.

### Notificación (72 horas)

Actualiza lo anterior y añade:

```text
AEV · General information:
  Nature of the vulnerability: [component and type of flaw, high level].
  How it is being exploited: [access needed, what the attacker does, what we have seen].

Incidente grave · General information about the nature of the incident:
  [What happened, since when, which systems or packages, how it was detected.]
Incidente grave · Initial assessment:
  Severity: [...]. Scope: [users, versions, downloads]. Confirmed: [...]. Not confirmed: [...].

Las dos:
Corrective or mitigating measures taken:   [date: downloads withdrawn, credentials rotated, fix in progress...]
Measures that users can take:              [1. ... 2. ...]
Considered sensitivity of information:     [what must not be shared yet, and why]
```

El formulario no obliga a rellenar las medidas en esta fase, pero el artículo 14 las pide: rellénalas siempre. Pedir que se retrase la difusión (*PEC*, solo en AEV) no alarga ningún plazo.

### Informe final

Repásalo antes de enviarlo: no se puede corregir.

```text
Las dos:
Corrective or mitigating measures taken:   [...]
Measures that users can take:              Update to Vaelik [version]: [link]. [Other steps]

AEV:
Date when the measure became available:    [fecha y hora UTC de la publicación]
Details about the security update:         [version, what it fixes, link, SHA-256]
Severity:                                  [level and why; CVSS if calculated]
Impact:                                    [data, functions and users affected]
Malicious actor:                           [what is known, or "Unknown"]

Incidente grave:
Applied and ongoing mitigation measures:   [...]
Severity / Impact:                         [detailed description of each]
Type of threat or root cause:              [most likely cause; "preliminary" if so]
```

Si al mes el incidente sigue abierto, envíalo igual, con lo que falta y cuándo se sabrá.

## Avisar a los usuarios

Es una obligación **aparte** de notificar (art. 14.8): a los afectados y, si procede, a todos, con lo que pueden hacer. No espera a la corrección ni al informe final, y no obliga a publicar detalles técnicos. Si no lo haces a tiempo, puede hacerlo INCIBE-CERT.

No sabemos quién usa Vaelik y **la app no busca actualizaciones ni recibe avisos**, así que el aviso tiene que ser público y estar en todos estos sitios:

1. **Aviso de seguridad de GitHub** (*Security → Advisories*). Es el principal, y también se puede leer por la API en JSON, lo que cubre el «formato legible por máquina» (**Interpretación**).
2. **Las notas de las versiones publicadas afectadas**, arriba del todo.
3. **El `README.md`**, arriba, mientras dure el riesgo.
4. **El tap de Homebrew**, en los `caveats` del cask: lo ve quien instala o actualiza.
5. **Respuesta directa** a quien informó y a cualquier afectado que conozcas.

```text
Aviso de seguridad de Vaelik · [fecha]

[Se está aprovechando un fallo de | Se ha alterado] Vaelik [versiones, sistemas].
Qué puede pasar: [una frase, sin detalles que ayuden al ataque].

Qué hacer ahora:
1. [Dejar de usar la versión X / desactivar la función Y / comprobar la huella del archivo].
2. [Actualizar a la versión Z: enlace] | [Aún no hay corrección; la publicaremos aquí].
3. [Si te ha afectado: cambiar en los servidores las claves y contraseñas guardadas].

Lo que todavía no sabemos: [...]. Próxima actualización: [fecha y hora].
Contacto privado: pestaña Security → Report a vulnerability.
```

Si alguien ha tomado la cuenta de GitHub, esos canales no son fiables: recupérala primero, y pide a INCIBE-CERT que ayude a difundir el aviso.

## Encaje con SECURITY.md

[SECURITY.md](../../SECURITY.md) promete plazos **a quien informa**: 3 días laborables para el acuse, 10 para la primera evaluación y publicación con la corrección o a los 90 días. Valen para los fallos que nadie está aprovechando. Si hay indicios de ataque o de descargas alteradas, mandan los plazos de esta página:

- La evaluación empieza al leer el reporte. Pide en la primera respuesta lo que falte: versión, sistema, registros y de dónde salió el paquete.
- El aviso a los usuarios no espera a la corrección ni a los 90 días.
- Di a quien informó que el caso se va a comunicar a INCIBE-CERT y a ENISA. No des su nombre sin permiso.

## Publicar la corrección

La corrección sale en la beta siguiente; las anteriores no se corrigen.

**Retirar descargas alteradas.** Revisa las versiones de este repositorio y el [tap de Hesperia Labs](https://github.com/hesperialabs/homebrew-tap). Para una versión anterior a la 0.5, consulta su procedencia en el [registro histórico](../plan/estado.md#evidencia-histórica-del-cliente) y avisa a quien controle ese canal. Primero guarda una copia y calcula sus huellas. Compáralas con tu copia de `SHA256SUMS`, no con la publicada, que también puede estar alterada. Después, devuelve la versión a borrador, sin borrarla; en el tap, la etiqueta es `openward-v…` hasta la 0.4.0-beta.10 y `vaelik-v…` después. Orden sin ensayar, desde una copia de este repositorio:

```bash
gh release edit v0.4.0-beta.6 --draft
```

**Preparar la beta:**

1. Trabaja en una rama **local** o en la [bifurcación privada del aviso](https://docs.github.com/es/code-security/tutorials/fix-reported-vulnerabilities/collaborate-in-a-fork). Ahí **no se ejecuta la CI**. Nada en commits, ramas ni issues públicos que explique el fallo antes de tiempo.
2. Ten listos la versión (`tool/bump-version.sh`), las notas, `SECURITY.md` y el texto del aviso **antes** de subir la corrección: al subirla, el fallo queda a la vista.
3. Sube, integra y etiqueta. La CI deja un borrador con los paquetes de los tres sistemas. Reserva unas dos horas: es lo que tardó la de la beta 6, porque a GitHub le faltaban máquinas macOS.
4. Comprueba las huellas, publica el borrador y actualiza el tap (`app/tool/release-tap.sh`).
5. Publica o actualiza el aviso con la versión corregida. **Apunta la hora**: desde aquí corren los 14 días del informe final de una AEV, salvo que ya hubiera medida paliativa.

Si la publicación estaba comprometida, no publiques nada hasta haber cambiado las credenciales y revisado los flujos de la CI y los últimos commits.

## Ensayo de 15 minutos

Una vez ahora y otra antes de abrir la sincronización; después, cada seis meses. **No envíes nada, ni guardes borradores en la plataforma**: no hemos encontrado un modo de prueba.

Supuesto: *un usuario escribe por el canal privado que el DMG de la última beta le pidió la contraseña del Mac al abrirlo y que su huella no coincide con la publicada.*

| Minuto | Qué haces |
|---|---|
| 0–2 | Abres un registro y apuntas la hora en UTC |
| 2–4 | Buscas la huella buena en tu carpeta y apuntas qué pedirías al usuario para descartar otra explicación, como una descarga de otro sitio |
| 4–6 | Decides con la tabla: ¿AEV, incidente grave o nada? ¿Desde qué hora cuenta? |
| 6–7 | Calculas los límites de 24 y 72 horas |
| 7–11 | Rellenas la alerta temprana en un archivo de texto |
| 11–12 | Entras en EU Login con el doble factor y compruebas que la plataforma carga. Sales sin registrarte |
| 12–14 | Escribes las tres primeras líneas del aviso a los usuarios |
| 14–15 | Apuntas qué te ha frenado y lo arreglas esta semana |

**Está bien si** la decisión es «incidente grave», la alerta queda lista para copiar y has podido entrar en EU Login. Comprueba también si las [fuentes](#fuentes) han cambiado.

## Fuentes

- Reglamento (UE) 2024/2847: [texto consolidado](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=CELEX:02024R2847-20241120), [original](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=CELEX:32024R2847) y [corrección de errores](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=OJ:L_202590555) del 2 de julio de 2025. Artículos 3, 13, 14, 64, 69 y 71. Para contar los plazos, [Reglamento 1182/71](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=CELEX:31971R1182).
- Comisión: [guía C/2026/6013](https://eur-lex.europa.eu/legal-content/ES/TXT/?uri=OJ:C_202606013), no vinculante (puntos 209–221); [página sobre notificación](https://digital-strategy.ec.europa.eu/en/policies/cra-reporting) y [preguntas frecuentes](https://ec.europa.eu/newsroom/dae/redirection/document/122331), v1.4.
- ENISA: [preguntas frecuentes](https://www.enisa.europa.eu/topics/product-security/single-reporting-platform-srp/frequently-asked-questions), [manual](https://www.enisa.europa.eu/topics/product-security/single-reporting-platform-srp/cra-srp-ar-user-manual) v1.6 y [glosario](https://www.enisa.europa.eu/topics/product-security/single-reporting-platform-srp/cra-srp-glossary2) v1.8 de la plataforma.
- INCIBE-CERT: [notificaciones CRA](https://www.incibe.es/incibe-cert/sobre-incibe-cert/notificaciones-vulnerabilidades-incidentes-CRA) y [guía práctica para fabricantes](https://www.incibe.es/sites/default/files/2026-11/Guia_CRA_para_fabricantes_ESP.pdf), noviembre de 2026.
