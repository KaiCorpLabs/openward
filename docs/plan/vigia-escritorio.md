# Vaelik · Vigía en escritorio

Inicio del trabajo el 2 de enero de 2027. Rama `codex/vigia-desktop`. Referencia visual aprobada en el prototipo web de Vigía con montaña. Se usa la parte de producto del prototipo. Las opciones para comparar dispositivos y escenas son herramientas de diseño.

Consultar la [validación de escritorio](vigia-validacion.md) para recorrer la copia local, revisar los 42 puntos de la auditoría y distinguir los resultados del laboratorio de las pruebas de lanzamiento pendientes.

## Punto de partida

La rama parte de [ca42aa30](https://github.com/hesperialabs/vaelik/commit/ca42aa3001b3e6bff5c23a4889ae7b17849e8500), posterior a la beta 0.5.0-beta.1. La [CI de ese commit](https://github.com/hesperialabs/vaelik/actions/runs/53215700292) pasó. La revisión en macOS con Flutter 3.47.6 encontró 1.870 pruebas de la app superadas, una exclusión de teclado por plataforma y cero avisos de análisis. Los escenarios adicionales descritos abajo quedan fuera de ese recuento.

| Cambio de Q6 | Qué se mantiene al rediseñar |
|---|---|
| [#167 · Hosts y formularios](https://github.com/hesperialabs/vaelik/pull/167) | Lector común de direcciones, selección al primer clic, apertura con doble clic o Intro, validación y deshacer. El botón con acción explícita funciona con una pulsación. |
| [#168 · Teclado y pestañas](https://github.com/hesperialabs/vaelik/pull/168) | La tabla de atajos sigue alimentando la ventana, el menú y la ayuda. Conservar la prioridad de los campos, el foco, los paneles, el arrastre y la numeración de nombres iguales. |
| [#169 · Temas](https://github.com/hesperialabs/vaelik/pull/169) | Extender los componentes, colores y medidas existentes. Comprobar los 18 temas, las esquinas rectas, la elección de contraste y la reducción de movimiento. Mantener las comprobaciones de `design_tokens_test`. |
| [#170 · Snippets y accesibilidad](https://github.com/hesperialabs/vaelik/pull/170) | Conservar la revisión del comando, la vinculación con su destino, los errores persistentes, los anuncios accesibles y la terminología en español e inglés. |

La futura reorganización de proveedores de Q7 se puede integrar por componentes. Los elementos de presentación se apoyarán en las acciones existentes de la aplicación. No crean un segundo modelo de conexión.

## Hallazgos que cambian la prioridad

Pruebas de widgets del commit de partida con datos sintéticos, sin conexión a servidores. Las medidas se refieren al espacio interior del componente en puntos lógicos.

| Caso | Observación reproducida | Criterio de salida |
|---|---|---|
| UX-01 · Destino | Al escribir el puerto 4934 y bajar a 49342, Intro y el clic en la fila eligen 49342. El botón Conectar elige 4934. | El botón y el teclado usan la misma selección explícita. Un cambio del texto invalida la selección anterior. Mantener el atajo del destino literal. |
| UX-02 · Entorno | La búsqueda de Atlas omite Producción en la paleta. Con 740 puntos de lista se pierde el entorno. Con 520 se pierde además la dirección. | Nombre, destino y entorno se distinguen al elegir. Retirar primero información secundaria como fecha o etiquetas. Asegurar la lectura del entorno por tecnologías de asistencia. |
| UX-05 · SFTP | Con 740 puntos al 100 % el nombre recupera 92 puntos. Al 200 % y 480 puntos mantiene cero. Hubo desbordamiento en seis de 51 combinaciones. El ancho útil disminuye al entrar las columnas opcionales. | Probar los mismos 17 anchos al 100, 150 y 200 %. Preservar ruta, selección y acceso al nombre completo al cambiar el diseño. |
| UX-06 · Difusión | Las cabeceras y la banda ya numeran destinos homónimos. Tras excluir el primero queda el segundo en la banda y en el árbol semántico. | Conservar la numeración y el botón de salida, también al cambiar panel, redimensionar y usar alias largos. Revisar con lector real antes del lanzamiento. |

Anchos de SFTP medidos en la revisión inicial, de menor a mayor, con una lista local y otra remota. Se probaron 480, 488, 520, 568, 600, 640, 680, 720, 740, 760, 800, 856, 900, 960, 1008, 1110 y 1280 puntos. Fallaron 640 y 680 al 150 %, y 480, 640, 680 y 720 al 200 %.

## Orden de ejecución

1. **Aislar la revisión.** Trabajar en la rama independiente y mantener el perfil de prueba separado del directorio, los temporales y las credenciales de la instalación de uso diario. Sin publicación ni cambios del número de versión.
2. **Lenguaje visual.** Mantener la V oficial y sus reglas de escala. Reservar la aurora y el retrato de Vigía para Inicio, la bienvenida y el bloqueo. Identificar hosts con paisaje, nombre y entorno. Dejar limpia el área de texto del terminal y mantener despejados los avisos de seguridad.
3. **Ventana y navegación.** Barra plegable, pestañas, accesos a biblioteca y herramientas, paleta y ajustes. Volver a Inicio sin cerrar pestañas. Respetar los controles nativos de ventana en cada sistema.
4. **Inicio.** Priorizar la sesión que se puede retomar. Mostrar alternativas pertinentes sin sesión, sin hosts o con varias conexiones. Diferenciar favoritos y recientes. Probar conexión rápida, importación, accesos locales y espacios de trabajo.
5. **Hosts.** Lista y tarjetas, filtros, entorno, favorito, ficha contextual, edición, grupos y personalización. Las preferencias visuales locales no cambian el formato del vault.
6. **Terminal.** Cabecera compacta con destino e identidad, herramientas plegables, búsqueda, snippets, historial, enfoque, división, difusión, desconexión y reconexión. Conservar el renderizador, los atajos, el destino del envío y el control de permisos. Abrir SFTP en la ruta actual solo si se conoce de forma fiable.
7. **Herramientas.** Revisar SFTP, transferencias, sesiones, espacios, túneles, claves, identidades, hosts conocidos, snippets, registros, importación y sus diálogos. Mantener las prestaciones de teclado, búsqueda, deshacer y confirmación.
8. **Primer uso y seguridad.** Llevar el sistema de diseño a Ajustes, Apariencia, Novedades, creación del vault, bloqueo, recuperación y errores. Probar salida y cancelación sin modificar el modelo de seguridad.
9. **Cuenta futura.** Preparar en desarrollo las vistas de alta, acceso, verificación, recuperación, dispositivos y Sync. La experiencia local permanece completa y sin cuenta. Aplicar el [ADR-010](../adr/ADR-010-monorepo-go-supabase.md). Solo se admite la identidad propia de Vaelik con Supabase Auth bajo Hesperia Labs. Ningún dato del ensayo va a un servicio. La contratación y la autorización de dispositivos requieren sus respectivas integraciones.
10. **Candidata.** Validar en macOS y preparar la comprobación de Windows y Linux. El trabajo móvil se aplaza. Los cambios de presentación de escritorio se deciden por plataforma, pues las tabletas comparten la disposición amplia.

## Verificación de cada entrega

- Comparar pantallas del prototipo y Flutter con contenido equivalente. Revisar teclado, puntero, menús, modo compacto, focos y estados intermedios.
- Probar 760 × 480, 1280 × 800 y ventanas amplias, texto hasta 200 %, español e inglés, contraste, temas claros y oscuros y movimiento reducido.
- Comprobar que cambiar pantalla o tamaño conserva sesión, ruta, foco y selección. Probar bloqueo durante una acción, cancelación y reconexión.
- Ejecutar pruebas de widgets, análisis, controles de identidad, galería y pruebas de accesibilidad. Diferenciar resultados medidos en Mac, pruebas de componentes simulados y validación pendiente en sistemas físicos.
- Mantener las pruebas de rendimiento y el presupuesto de componentes montados con miles de hosts. Revisar que las animaciones se detienen en reposo o fuera de pantalla y medir el uso durante una sesión.

Este trabajo no habilita servicios alojados, comandos automáticos, cobros ni distribución pública. La aprobación de una versión comercial sigue el [plan de lanzamiento](lanzamiento.md).
