# Contribuir a Vaelik

Gracias por tu interés. Vaelik está en fase 1, con una beta de escritorio, y **no acepta contribuciones de código de fuera**: el repositorio tiene todos los derechos reservados ([LICENSING.md](LICENSING.md)). Los issues y los [avisos de seguridad](SECURITY.md) sí son bienvenidos.

Lo que sigue es cómo trabaja el equipo.

## Antes de empezar

- **Decisiones de arquitectura:** se proponen como ADR en [`docs/adr/`](docs/adr/) (estado, contexto, decisión, alternativas, consecuencias, validación). Un cambio que contradiga un ADR aceptado necesita un ADR nuevo.
- **Spikes:** el código de `spikes/` es desechable y no se importa desde `core/`.
- **Idioma:** issues, PRs y documentación en español o inglés.

## Comprobaciones

Desde un clon recién hecho, `make setup` deja las herramientas listas (ver el [README](README.md#desarrollo)).

```bash
make lint     # rustfmt + clippy con -D warnings
make test
make deny     # licencias y avisos de seguridad de las dependencias
```

Antes de integrar en `main` o publicar una versión, comprueba que la CI de GitHub Actions ha pasado para el commit de la PR. En el repositorio público se ejecuta en runners de GitHub para Linux, macOS y Windows. Para reproducir un fallo en tu equipo puedes ejecutar la prueba afectada, `make ci-quick` o, en macOS, `make ci`.

El núcleo prohíbe `unsafe` (`unsafe_code = "forbid"`). Las únicas excepciones son crates de FFI aislados y revisados (bindings de Flutter, firmantes de plataforma, motores en C), un préstamo del descriptor del terminal local en `vaelik-pty` y el asignador de memoria con el que miden las pruebas, `vaelik-measure`.

## Textos de la app

Están en `app/lib/l10n/app_es.arb` y `app_en.arb`; tras cambiarlos, `flutter gen-l10n` desde `app/`. En español de España, de tú y sobrios.

| Concepto | En español | En inglés |
|---|---|---|
| Escribir en varios paneles a la vez | difusión | broadcast |
| Lo que el servidor dice al conectar | mensaje del servidor | banner |
| Llegar a un host pasando por otros | saltos entre hosts | host chaining |
| Crear un host guardado | nuevo host | new host |
| Cifrado que resiste a un ordenador cuántico | poscuántico, con una frase que lo explique | post-quantum |
| Dónde se guardan hosts, claves y snippets | vault | vault |
| Comando guardado para reutilizarlo | snippet | snippet |
| Hoja de recuperación del vault | kit | kit |

- Los nombres de productos, archivos y protocolos no se traducen: tmux, Mosh, SOCKS, Keychain.
- Un texto no se reutiliza dentro de otro ni se pasa a minúsculas en el código: cada frase tiene su clave, con huecos para lo que cambia.
- Fechas, horas y números salen de `app/lib/l10n/formats.dart`, que los escribe según la región del sistema. Solo los nombres de archivo llevan un formato fijo.

## Datos de prueba

No incluyas en el repositorio grabaciones de terminal, capturas ni logs con hosts, usuarios, rutas o claves reales. Graba en contenedores desechables con datos sintéticos.

## Firmar los commits

Firma cada commit con `Signed-off-by` ([Developer Certificate of Origin](https://developercertificate.org/)):

```bash
git commit -s
```

## Si algún día se aceptan contribuciones

No está decidido ([ADR-011](docs/adr/ADR-011-nombre-y-marca.md)). Si se aceptan, todas (cliente, especificación y documentación) requerirán un acuerdo de licencia de contribuidor (CLA). **No cedes el copyright:** concedes una licencia amplia que permite ofrecer Vaelik con la licencia que haga falta, por ejemplo en la App Store. El motivo está en el [ADR-007](docs/adr/ADR-007-licencias-y-contribuciones.md).
