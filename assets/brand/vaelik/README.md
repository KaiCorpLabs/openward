# Vaelik: marca

Identidad aprobada el 30 de diciembre de 2026: una V cuyos brazos son las orejas y las mejillas de un lobo, con el `>` de la consola dentro. Sustituye a [Umbral](../umbral/README.md), que se conserva como historia.

## Archivos

Todo está en `svg/`, en vectores y con colores lisos. El símbolo y el lobo son de trazos rectos, salvo el túnel de `lobo-tunel`.

| Archivos | Qué son |
|---|---|
| `simbolo-*` | El símbolo, en un lienzo de 1024 × 1024 |
| `simbolo-*-pequeno` | El mismo símbolo hasta 48 px, con trazos más anchos y el `>` más grande |
| `vaelik-nombre-*`, `vaelik-horizontal-*`, `vaelik-vertical-*` | El nombre, solo o con el símbolo al lado o encima |
| `lobo-*` | El lobo: tranquilo, conectando (quieto y animado), bloqueado, de guardia y en el túnel. `lobo-cabeza` es la cabeza sola y `lobo-turquesa`, la versión para camisetas y pegatinas |
| `peine-*` | El fondo de arcos |

Los colores van en el nombre del archivo: `oscuro` y `claro` son los del fondo sobre el que se pone; `negativo` y `positivo`, de un solo color, también para fondo oscuro y claro; `turquesa`, para fondo turquesa.

Las letras del nombre salen de Instrument Sans (SIL OFL 1.1), convertidas en trazados y con la «l» y la «k» recortadas.

## Colores

| Color | Valor | Dónde |
|---|---|---|
| Grafito | `#12161B` | Fondo del icono y la V sobre claro |
| Hueso | `#F3F0EA` | La V sobre oscuro |
| Turquesa | `#3CC8B0`, o `#0B8A78` sobre claro | El `>` |

## Reglas

- El turquesa se reserva para el `>`, los ojos del lobo, el botón principal y lo que está conectado.
- Colores lisos: sin brillos ni degradados.
- El `>` va solo, nunca `>_`.
- El lobo mira tranquilo. Sus ojos nunca se inclinan hacia dentro.
- El lobo no sustituye al símbolo.
- En la app, el lobo sale en tres sitios: cuando no hay hosts, mientras se conecta y con el vault bloqueado. Nunca junto a un terminal en uso ni en un aviso de seguridad.

## En la app

- **El símbolo** es `VaelikMark` ([vaelik_mark.dart](../../../app/lib/ui/vaelik_mark.dart)). La V va en el color del texto del tema y el `>`, en su acento.
- **El lobo** es `Wolf` ([wolf.dart](../../../app/lib/ui/wolf.dart)), con sus propios colores en todos los temas. Mientras se conecta, el `>` se abre en los dos ojos y vuelve; con «Reducir movimiento» se queda quieto.

Los dos llevan copiados los trazados de estos SVG, y `vaelik_mark_test.dart` y `wolf_test.dart` fallan si dejan de coincidir.

## Iconos

[`app/tool/make_icons.dart`](../../../app/tool/make_icons.dart) los dibuja desde los SVG, sin imágenes intermedias:

```sh
cd app
fvm flutter test --no-pub tool/make_icons.dart
```

| Sistema | Archivos en `app/` | Cómo se dibuja |
|---|---|---|
| macOS | `macos/Runner/Assets.xcassets/AppIcon.appiconset/` | Placa de 824 en un lienzo de 1024, con radio 185 y sombra desde 64 px |
| Windows | `windows/runner/resources/app_icon.ico` | La misma placa, de 16 a 256 px |
| Linux | `linux/vaelik.png`, `linux/icons/hicolor` | La misma placa, a 512 px, y a 48, 128 y 256 px para el menú de aplicaciones |
| iOS | `ios/Runner/Assets.xcassets/AppIcon.appiconset/` | A sangre y sin canal alfa; iOS redondea las esquinas |
| Android | `android/app/src/main/res/mipmap-*` | Icono adaptativo: el símbolo dentro del círculo seguro de 33 dp de radio, sobre grafito, y su versión de un color |
| Android, notificaciones | `android/app/src/main/res/drawable-*/ic_stat_vaelik.png` | La silueta pequeña, en blanco |

Hasta 48 px se usa el dibujo pequeño. El icono es siempre el oscuro; el claro solo se exporta a `app/build/branding/`.
