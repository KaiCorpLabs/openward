# Vigía en escritorio · Evidencia de revisión

2 de enero de 2027 · Rama `codex/vigia-desktop` · Base [ca42aa30](https://github.com/hesperialabs/vaelik/commit/ca42aa3001b3e6bff5c23a4889ae7b17849e8500) · [Plan y diagnóstico inicial](vigia-escritorio.md)

El objetivo de esta entrega es decidir si la implementación de escritorio reproduce el diseño aprobado y mantiene operativos los flujos existentes. La versión conserva el identificador de producto 0.5.0-beta.1, compilación 41. La copia de revisión tiene su propio identificador de aplicación. Cualquier publicación sigue sujeta al [plan de lanzamiento](lanzamiento.md).

## Cómo recorrer la copia local

1. Abrir **Vaelik Vigía**. Elegir **Explorar con ejemplos locales** para probar el producto con datos ficticios. **Probar el primer inicio** abre el recorrido de protección y la guía con una biblioteca vacía. Al salir y volver a abrir se crea un perfil nuevo.
2. En Inicio, conectar a **Atlas**. Pulsar **Estado del sistema** en Snippets. Se debe ver `uptime` escrito. Intro solicita una respuesta simulada. Con ⌘F buscar `average`, comprobar la coincidencia y volver con Esc. El teclado debe regresar al mismo terminal.
3. Abrir **SFTP** desde Atlas. Seleccionar `readme.txt` y descargarlo en el directorio temporal mostrado. Entrar en `reports`, cambiar de pestaña y regresar. Comprobar que se conservan la ruta y la sesión. El servidor presenta un árbol de lectura en memoria.
4. En **Hosts**, probar lista, tarjetas, filtros y F6. Revisar el usuario y el entorno de **Brisa**. Abrirla y comparar ambas sesiones. Desde **Espacios**, revisar **Guardia de producción** y cancelar. Repetir aceptando para probar varias conexiones. Comprobar a qué sesiones se enviará una orden antes de probar difusión.
5. Probar las herramientas y cambiar el aspecto. **Ajustes → Cuenta y Sync · Demo** permite recorrer el alta, el acceso, la verificación, la recuperación, la autorización de equipos y los estados de Sync con datos simulados. La cuenta prevista pertenece a Vaelik y usará Supabase Auth. El alcance de sesión, dispositivo y plan se define en [ADR-010](../adr/ADR-010-monorepo-go-supabase.md).

**Usar solo datos desechables.** La biblioteca de ejemplo carece de cifrado. Las carpetas de datos, inicio y temporales se crean con acceso privado bajo el directorio temporal del sistema. Pueden quedar archivos de la revisión tras salir. Esta copia conserva la funcionalidad de un cliente de escritorio. Un terminal local, un host que se añada, un túnel que se active y los archivos que se elijan manualmente tienen efectos reales.

Al elegir ejemplos, un proceso auxiliar escucha únicamente en `127.0.0.1` y un puerto asignado por el sistema. Cada apertura genera una identidad de laboratorio y una clave de servidor nuevas. La clave pública llega por una tubería privada y se fija en el perfil temporal antes de conectar. El auxiliar vincula su vida a la tubería. Al salir de la aplicación termina y retira el archivo de identidad. No ejecuta procesos, no reenvía conexiones y no lee archivos del Mac en respuesta a comandos. Las cinco cuentas aceptan un conjunto reducido de instrucciones. El valor de usuario identifica a cada servidor simulado. El cliente, el transporte SSH, la cuadrícula, la búsqueda y la transferencia son reales.

## Comprobaciones

| Ámbito | Evidencia | Límite |
|---|---|---|
| Base anterior | 1.870 pruebas de Flutter correctas. Una exclusión por plataforma. | Base de comparación previa al rediseño. |
| Rama de escritorio | 2.039 pruebas de Flutter superadas. Cero fallos. Dentro del total, la ejecución específica de Vigía y tokens cubre 153 casos. | Una omitida en plataformas Apple por [Num Lock](../../app/test/terminal_input_test.dart#L774). |
| Identidad y estilo | Análisis estático, formato, tokens, nombres e identidad. Coinciden las 222 claves de texto de Vigía en español e inglés y los marcadores comprobados. | Comprobar de nuevo en CI al incorporar la rama. |
| Motor y servidor de ensayo | 109 pruebas de la biblioteca SFTP, una del ejemplo y Clippy sin avisos. El recorrido adicional con el motor nativo confirmó SSH, cambio de pestaña, búsqueda y descarga. En la app compilada se reprodujeron la conexión a Atlas, la inserción de `uptime` sin ejecutarlo, su ejecución explícita, la transferencia de 76 bytes y el cierre del auxiliar. | Solo laboratorio local. El auxiliar es un ejemplo de desarrollo. |
| macOS | Paquete de prueba arm64 y x86_64, firma ad hoc e integridad del DMG comprobadas. Recorrido en Apple Silicon de la app de revisión firmada por separado. | Falta el canal de entrega comercial. |
| Plataformas | macOS 27.2.1 sobre Apple Silicon. Flutter 3.47.6 y Rust 1.99.0. | No consta una ejecución nativa de esta rama en Windows, Linux ni Mac Intel. |

La app normal parte de `lib/main.dart`. El selector `VAELIK_VIGIA` activa la composición en equipos de escritorio. `--dart-define=VAELIK_VIGIA=false` permite comparar el diseño anterior. La decisión se toma por plataforma, incluso en tabletas grandes. Los paisajes solo se empaquetan para macOS, Windows y Linux. El destino de desarrollo `tool/vigia_preview.dart` recibe la maqueta de cuentas y el ejemplo local por separado. La aplicación normal no incorpora esos recorridos de prueba.

Se comprobó el paquete local con `bash tool/package-macos.sh --snapshot` usando las dependencias ya resueltas. Se ejecutaron `hdiutil verify`, `codesign --verify --deep --strict`, `lipo -archs` y `python3 -B .github/scripts/check_size.py macOS`. Se comprobó la ausencia de `vigia-review` en el destino normal y la presencia de ambas arquitecturas del ejecutable. Los límites aplican el margen del 5 % sobre la referencia de 0.4.0-beta.8 del repositorio. La comprobación de arquitectura no incluye una ejecución en Intel.

| Artefacto macOS | Referencia en bytes | Medido en bytes | Límite en bytes | Cambio |
|---|---:|---:|---:|---:|
| DMG local | 60.733.115 | 61.824.186 | 63.769.770 | +1,8 % |
| Ejecutable con el núcleo | 74.763.312 | 75.492.256 | 78.501.477 | +1,0 % |

### Del prototipo a Flutter

Se han comparado Inicio, Hosts y Terminal con las capturas del prototipo web. Para evitar mezclar un ejemplo gráfico con una sesión autenticada se identifican por separado las capturas de widgets con datos sintéticos y las del laboratorio SSH. En el terminal de referencia el texto se pinta con el renderizador de Vaelik a partir de una trama preparada. En el laboratorio el texto procede del servidor de ensayo. El color de un entorno es una ayuda adicional. La etiqueta, el usuario, el puerto y el destino conservan prioridad.

- La barra de ventana reserva los controles del sistema y el arrastre. Inicio mantiene vivas las sesiones. El ancho de la navegación y el panel de herramientas dependen del espacio disponible.
- Las acciones de conexión, permisos, confirmación y recuperación siguen el comportamiento del cliente. Existe una salida de cancelación antes de actuar. La búsqueda comparte la cabecera para dejar libre la cuadrícula.
- La composición reutiliza la V y la firma vectorial. Vigía con montaña, las tres poses y los fondos se reservan para entrada, espera y navegación. La consola conserva un fondo limpio. Los tres fondos de escritorio se empaquetan en WebP a las dimensiones originales. Suman 885.152 bytes frente a los 7.086.473 bytes de los PNG del prototipo.
- Los nombres de lugares se aplican a los hosts mediante preferencias locales. Cambiar de paisaje no modifica el formato del almacén. Los datos de cuenta son independientes de las sesiones SSH.

### Medición

Se midieron los primeros 130 s de una ejecución nativa AOT de revisión en macOS con navegación, confianza de host, conexión, inserción de comando, búsqueda y paneles. La instrumentación temporal recogió duraciones y marcas de tiempo. Se excluyeron pulsaciones concretas, coordenadas, datos del servidor y contenido del terminal. La app entregada no incluye esta instrumentación. La muestra precede a los últimos ajustes de SFTP y del laboratorio. Los percentiles se calcularon por rango más próximo sobre 1.314 fotogramas.

| Fase en ms | p50 | p95 | p99 | Máximo | Más de 16,67 ms |
|---|---:|---:|---:|---:|---:|
| Construcción de la interfaz | 0,314 | 1,412 | 4,277 | 25,007 | 3 |
| Rasterización | 0,682 | 2,240 | 5,849 | 15,234 | 0 |
| Intervalo total de Flutter | 1,304 | 5,376 | 57,516 | 101,152 | 32 |

El intervalo total incluye la espera desde la señal vertical hasta el inicio de la construcción. Esa espera superó 16,67 ms en 24 muestras y ocupó 81,93 ms del intervalo máximo. El tramo entre el inicio de construcción y el fin de rasterización superó 16,67 ms en seis ocasiones. No se pueden sumar estos grupos. Hay solapamiento. La muestra orienta la investigación de picos y deja pendiente medir presentación en pantalla, fotogramas perdidos, entrada y tiempo de red por separado con hardware representativo de lanzamiento.

Con 2.000 hosts a 1.400 × 900 se contó cuántas instancias de `HostPortrait` se construyen al saltar de principio a fin de la barra de desplazamiento. La referencia es la primera implementación de Vigía antes del ajuste de listas.

| Superficie | Antes | Después | Montadas al final |
|---|---:|---:|---:|
| Favoritos de Inicio | 2.128 | 52 | 32 |
| Lista de Hosts | 1.988 | 12 | 12 |
| Tarjetas de Hosts | 1.998 | 8 | 8 |

La prueba mide trabajo de construcción y conserva una cota de regresión en [vigia_performance_test.dart](../../app/test/vigia_performance_test.dart). La comprobación de SFTP usa los 17 anchos del plan al 100 %, 150 % y 200 %. A 740 puntos y escala normal el espacio útil para nombre pasó de 92 a 204. A 480 puntos y escala doble pasó de 0 a 162. Se añadieron casos a 500 × 420 de área interna que comprueban selección, filtro, orden y acceso al botón de transferencia.

### Inicio en ventanas compactas

La ilustración de Vigía se adapta al ancho del destino con la fuente y la escala elegidas. Si el retrato obligara a acortar el usuario, el servidor o el puerto, la dirección recibe el ancho completo. Cuando siga sin caber, la elipsis central preserva el extremo final y el valor completo se ofrece al pasar el puntero y en el árbol de accesibilidad.

La comprobación de [contraste](../../app/test/vigia_contrast_test.dart) pinta la fotografía y los degradados de Flutter sin el texto. En la zona reservada para la dirección, compara el color de texto con cada píxel del fondo. El mínimo de nueve combinaciones fue **5,12 a 1**. La prueba cubre cinco anchos de tarjeta con el retrato, dos extensiones de texto a 978 puntos y tres recortes sin retrato. La condición de regresión exige al menos 4,5 a 1 en todas las zonas medidas. Este resultado describe ese fondo, no toda la interfaz.

Con las [variantes de escritorio de Flutter](../../app/test/vigia_desktop_test.dart) se probó un recorrido en inglés. La prueba pasa de 760 × 480 a 1.280 × 800 y vuelve a la ventana inicial con la misma sesión. Usa ⌘F en el perfil de Mac y Ctrl+Mayús+F en el de PC. La búsqueda se conserva al ampliar y se cierra con Esc. Se usaron los valores de plataforma de macOS, Windows y Linux en Flutter sobre un único Mac. Tanto la barra de ventana nativa como los servicios del sistema siguen siendo los de macOS.

### Incidencia pendiente en macOS

En la compilación de revisión, tras **Ajustes → Cuenta y Sync · Demo → Crear cuenta → Cerrar**, se volvió a ver Ajustes. Al pulsar Hosts se vio la biblioteca y el inspector. La consulta automatizada de accesibilidad de la ventana continuó devolviendo el diálogo de ejemplo. También se observó una lectura anterior al pasar de Inicio a Ajustes. La prueba no determina el origen de la discrepancia ni el comportamiento de VoiceOver.

Se añadió el recorrido al [ensayo de integración local](../../app/tool/vigia_review_test.dart). Este activa acciones semánticas de Flutter. Al cerrar, desaparecen del árbol el diálogo y el correo ficticio. Vuelve el botón de cuenta y se puede activar el botón de Hosts con su recuento. El árbol de la biblioteca contiene Atlas. El ensayo pasó. Queda repetir el caso V5 en el lector del sistema, comprobar la vuelta del foco al control de origen y comparar el resultado con la lectura de Accesibilidad de macOS.

## Correspondencia con la auditoría

Las 42 referencias conservan la numeración de la auditoría de la beta. La tabla documenta el cambio o la evidencia de escritorio de cada punto. Una prueba de componentes verifica un estado programado. La aceptación de ese estado por personas y la validación del canal comercial se indican aparte.

| ID | Área | Cambio o verificación pendiente |
|---|---|---|
| UX-01 | Conexión rápida | Botón e Intro usan la misma selección explícita. Editar el texto la invalida. Se comprueban puertos con prefijo común y destinos literales. |
| UX-02 | Entorno | El entorno textual acompaña nombre y destino en los selectores y la ficha. La revisión de espacios identifica y cuenta las sesiones por entorno antes de abrirlas. |
| UX-03 | Formulario táctil | Solo iOS. Pendiente de la fase móvil. |
| UX-04 | Guía de iPhone | Solo iOS. Pendiente de la fase móvil. |
| UX-05 | Archivos | SFTP retira primero las columnas secundarias. Las 51 combinaciones originales conservan el acceso a los dos nombres. En ventanas bajas se puede ordenar desde el menú de carpeta. |
| UX-06 | Difusión | Los paneles homónimos conservan su número. Se puede revisar el conjunto de receptores, excluir y parar. Falta evaluación con VoiceOver real. |
| UX-07 | Protección | La entrada identifica Vaelik, el almacén, la recuperación, la opción recomendada y sus alternativas. Falta la prueba de comprensión con cinco personas. |
| UX-08 | Cifrado móvil | Solo iOS. Pendiente de la fase móvil. |
| UX-09 | Primera tarea | La guía permite ir a conexión rápida o importación directamente. Restaurar se ofrece antes de crear datos. Las preferencias son opcionales. |
| UX-10 | Inicio | Una acción principal según la sesión, la biblioteca o el perfil vacío. Favoritos, recientes y espacios aparecen según su utilidad. La barra global se distingue del campo rápido. La ilustración se adapta al espacio que deja la dirección. |
| UX-11 | Identificación | Filas de varias líneas y elipsis central en el destino para conservar usuario, sufijo, IPv6 y puerto. El valor completo tiene representación accesible. |
| UX-12 | Paleta | Se separan retomar, conectar de nuevo, SFTP e insertar o ejecutar. Se conserva la identidad de la sesión aunque cambie el host guardado. |
| UX-13 | Dirección en iPhone | Solo iOS. Pendiente de la fase móvil. |
| UX-14 | Editor de host | El destino y la autenticación preceden a la organización. El editor diferencia alta y edición y mantiene las opciones heredadas. |
| UX-15 | Errores | Corregir nombre, dirección o puerto retira el aviso y su anuncio. Guardar vuelve a validar y dirige el foco. |
| UX-16 | Confianza en el móvil | Solo iOS. Pendiente de la fase móvil. |
| UX-17 | Rechazo y fallo | La cancelación y la huella rechazada ofrecen volver a Hosts. Una avería de red permite revisar o reintentar. Se comprobó rechazo manual y aceptación posterior en el laboratorio. |
| UX-18 | Búsqueda en terminal | El campo ocupa la cabecera. En el ensayo autenticado ⌘F encontró la coincidencia, Esc devolvió el foco y las dimensiones de la cuadrícula se conservaron. |
| UX-19 | Dividir | La primera opción repite el origen local o remoto. Las pestañas que se mueven se distinguen de conexiones nuevas. Si se borra el host de origen, Intro no abre otra sesión. |
| UX-20 | Cierre | Se nombra el panel o pestaña y se enumeran los destinos afectados. Cancelar conserva las sesiones. Se prueban uno, dos y cuatro paneles. |
| UX-21 | Estabilidad | Paleta, división y selección de comandos mantienen el campo en su sitio durante el filtrado. Se prueban resultados vacíos y texto aumentado. |
| UX-22 | Ajustes táctiles | Solo iOS. Pendiente de la fase móvil. |
| UX-23 | Apariencia | Navegación por secciones y vista previa adaptativa. Se comprueba una altura de 390 puntos y escala doble. |
| UX-24 | Contraste | Medidas de píxeles en Grafito y Papel. El borde del campo rápido llegó a 3,69 y 3,28 y el de búsqueda de Hosts a 3,90 y 3,06 respectivamente. Se comprueban reposo, foco y contraste reforzado. El contraste mínimo de la dirección sobre nueve fondos medidos fue de 5,12 a 1. |
| UX-25 | Accesibilidad | Se prueban etiquetas, roles, contraste, Tab, F6 y el cierre de diálogos. Flutter retiró el alta de prueba del árbol semántico, pero la lectura automatizada de macOS devolvió el diálogo anterior. Pendiente contrastar con VoiceOver. |
| UX-26 | Túneles | La vista previa usa datos válidos, distingue las tres direcciones y explica el alcance. La revisión no inicia ningún túnel automáticamente. |
| UX-27 | Snippets | Insertar para revisar es la opción de creación. El panel de sesión inserta sin enviar. Se comprueba que una pestaña movida o cerrada no redirija un envío. |
| UX-28 | Estados vacíos | Acciones dependientes de lo que falta en biblioteca, espacios, claves y registros. Las vistas reaccionan a cambios de datos. |
| UX-29 | Registro de sesiones | Sesiones, grabaciones, tamaño y conservación se explican por separado. Se prueban listas con y sin contenido grabado. |
| UX-30 | Arranque | Fondo de AppKit y Flutter coordinado con los temas iniciales. Firma y carga diferida sin una espera mínima obligatoria. Falta validación cuadro a cuadro en los equipos de salida. |
| UX-31 | Espera | Se evita el destello en conexiones rápidas. En rutas con saltos, el diagrama sustituye al retrato. En movimiento reducido se conserva el estado estático. |
| UX-32 | Distribución | El DMG de prueba se ha verificado y cumple el presupuesto de tamaño de macOS. Pendientes firma comercial, notarización, instalación, actualización, migración, recuperación y reversión mediante los canales de publicación. |
| UX-33 | Sesión autenticada | Se verificaron terminal, búsqueda y descarga con el motor real y respuestas controladas por bucle local. Faltan mediciones de red y entrada con la candidata firmada, lectores y equipos representativos. |
| UX-34 | Navegación | Barra plegable, acceso a Hosts y Ajustes, indicadores de desplazamiento, retorno de foco y navegación completa en ventana baja. |
| UX-35 | Importación | Se centralizan archivo, formatos y copia de seguridad. Los programas se buscan por decisión del usuario. Se prueba CSV al 150 %. |
| UX-36 | Versión | Acerca de, Novedades e informe comparten versión, canal y número de compilación. El proceso de cambio de versión actualiza también el número de reserva. |
| UX-37 | Marca | Firma vectorial y V en los espacios de identidad. Los paisajes identifican destinos. Se prueban las superficies con los 18 esquemas. |
| UX-38 | Lenguaje | Se revisan los textos de los flujos nuevos en español e inglés y se mantiene la paridad de recursos. El informe de validación incluye las convenciones de texto. |
| UX-39 | Ventana | Menú nativo por alcance de sesión, panel, pestaña y ventana. Pendiente validar si hace falta separar sesiones entre varios monitores. |
| UX-40 | Favoritos | Selección, apertura, reordenación con teclado y cancelación de arrastre se comprueban por separado. Se conserva el foco en el destino tras moverlo. |
| UX-41 | Continuidad | La guía mantiene controles y posición de avance. Se respetan movimiento reducido, visibilidad y pausa de animaciones. El texto de consola permanece estable. |
| UX-42 | Archivos táctiles | Solo iOS. Pendiente de la fase móvil. |

## Convenciones de texto

| Español | Inglés | Uso |
|---|---|---|
| Host | Host | Entrada guardada que se selecciona y edita. |
| Servidor | Server | Equipo al que apunta una conexión. |
| Almacén de claves y conexiones | Vault | Protección local. Al volver a mencionarlo se puede abreviar. |
| Insertar para revisar | Insert for review | Escribe en el destino sin enviar Intro. |
| Ejecutar al enviar | Run on send | Solicita ejecutar en los destinos que se han revisado. |
| Volver a la sesión | Return to session | Activa un controlador existente. Abrir otra conexión crea un controlador nuevo. |
| Cerrar panel / pestaña | Close pane / tab | El alcance se nombra y se conserva en el menú y en las ayudas accesibles. |

## Reproducir en macOS

Desde la raíz del repositorio con los requisitos de [desarrollo](../../README.md#desarrollo), Flutter 3.47.6 en el PATH y las dependencias guardadas localmente. La ruta de salida del ejemplo debe ser nueva. Los comandos de pruebas generales se ejecutan sin el servicio de ensayo. El último comando ejecuta por separado el recorrido autenticado en un perfil temporal.

```bash
python3 -B .github/scripts/check_old_name.py
python3 -B .github/scripts/test_identity.py
(cd core && cargo test --offline --locked -p vaelik-sftp --lib --example vigia_review)
(cd core && cargo clippy --offline --locked -p vaelik-sftp --all-targets -- -D warnings)
cd app
flutter pub get --offline --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub --concurrency=4 -r expanded test/
bash tool/preview-vigia-macos.sh "$(mktemp -d)/Revision"
bash tool/check-vigia-macos.sh
```

Para conservar capturas, añadir `--dart-define=VAELIK_GALLERY=/ruta/absoluta` tanto a `flutter test` como al script de comprobación. Usar una carpeta nueva y privada. Si se quiere volver a compilar el destino normal tras la revisión, ejecutar `flutter build macos --release --no-pub --target=lib/main.dart`. Abrir solo la copia preparada por el script al ensayar en el Mac de uso diario.

### Matriz para la validación nativa

Usar perfiles desechables y servidores de ensayo en cada equipo. Registrar versión y arquitectura del sistema, paquete, tamaño de la ventana, escala del sistema, escala de texto, idioma, tema y lector de pantalla. Guardar una captura o traza sintética por incidencia. Separar los fallos de los controles del sistema de los de la superficie Flutter. Marcar cada caso como superado, pendiente o fallido y enlazar la incidencia si corresponde.

| Caso | Acción | Señal de aceptación |
|---|---|---|
| V1 · Ventana | Cambiar tamaño, maximizar y restaurar. Mover entre pantallas con escalas diferentes. Arrastrar una pestaña. | El encabezado se puede arrastrar, los botones de ventana quedan libres y mover una pestaña conserva la sesión y el foco. Revisar la barra de AppKit en Mac y la del sistema en Windows y Linux. |
| V2 · Escritura | Con un teclado español escribir acentos, @, corchetes y una secuencia de composición antes y después de cambiar de pestaña. | El terminal recibe una sola copia de lo escrito. El editor de hosts mantiene sus propios atajos y la cuadrícula conserva el cursor. |
| V3 · Flujo de trabajo | En una sesión de prueba buscar con ⌘F o Ctrl+Mayús+F. Ampliar, cancelar, abrir Archivos, entrar en una carpeta y regresar. | La búsqueda sobrevive al cambio de tamaño, Esc devuelve el foco y la carpeta persiste en SFTP. La descarga coincide con el archivo de ensayo. |
| V4 · Riesgo | Abrir dos sesiones con el mismo nombre en entornos distintos. Dividir, revisar destinatarios, excluir un panel y cancelar el cierre. | Se distingue la numeración de cada panel. Ninguna acción alcanza un destino excluido. Al cancelar se mantiene el estado. |
| V5 · Accesibilidad | Repetir desde Inicio con VoiceOver en macOS, Narrador en Windows y Orca en Linux. Probar Tab, Mayús+Tab y F6 sin ratón, contraste reforzado y movimiento reducido. | Se anuncian nombre, estado y entorno en el orden de lectura. El foco es visible y vuelve al control que abrió la ficha. Los datos esenciales también están disponibles sin color ni movimiento. |
| V6 · Protección | Iniciar sin datos, cancelar la protección antes de guardar, volver a entrar con un perfil de ensayo preparado y bloquear durante una sesión. | El contenido anterior queda oculto hasta desbloquear. La cancelación no sustituye ni elimina datos. Confirmar las opciones de protección que realmente ofrece cada plataforma. |
| V7 · Distribución | Instalar la candidata en un equipo de prueba con una copia de datos ficticios de la beta. Actualizar, restaurar desde copia y ensayar la vuelta a la versión anterior admitida. | Los elementos esperados, preferencias y permisos coinciden con la copia de referencia. La aplicación distribuida comienza con el flujo de producto. No se ofrece el selector de ejemplos ni la cuenta simulada. |

La tabla es el protocolo de validación. La evidencia de esta rama figura en **Comprobaciones**. Cada plataforma necesita su propia ejecución antes de dar por superada la matriz.

### Lo que sigue antes del lanzamiento

- Revisar los controles de ventana, menús, atajos de teclado, fuentes, densidad y escalado en Windows y Linux con sus activos de distribución. Repetir la prueba de arranque y la matriz de tamaños. Comprobar en un Mac Intel si esa arquitectura se admite en la distribución.
- Repetir en hardware con VoiceOver, teclado externo, alto contraste y reducción de movimiento. Un protocolo mínimo debería cubrir encontrar Producción, rechazar una huella, volver, reanudar, dividir, excluir un panel y cerrar el correcto. Validar la comprensión de las opciones de protección con personas nuevas.
- Probar con la candidata firmada la instalación, la actualización con una copia de prueba, la cancelación, la recuperación y la reversión. Cotejar las entradas, claves, historial y grabaciones siguiendo las garantías de cada copia.
- Mantener fuera de la compilación comercial los datos de ensayo. La cuenta real requiere el proyecto de Supabase de Vaelik, correo y enlaces de retorno propios, autorización de equipos y la política de Sync. La experiencia local debe seguir siendo utilizable sin una cuenta.
