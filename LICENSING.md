# Licencias

**Desde el 2026-11-10, todo el repositorio tiene todos los derechos reservados** ([LICENSE](LICENSE)). Solo se permite ver el código en GitHub y usar las versiones compiladas que publicamos. No se puede copiar, modificar, redistribuir ni usar en otros productos, ni usar para entrenar modelos de IA. Lo decide la [revisión del 2026-11-10 de ADR-007](docs/adr/ADR-007-licencias-y-contribuciones.md#revisión-del-2026-11-10).

- **Lo publicado antes**, hasta el commit `945fbbe` (2026-11-10), salió con Apache-2.0, salvo `spec/` y `docs/`, que salieron con CC-BY-4.0. Esas licencias se siguen aplicando a esas copias.
- **Abrir el código no está decidido.** El plan de noviembre, publicar el cliente con GPL-3.0 y las especificaciones con CC-BY-4.0 al lanzar la Community, ya no es un compromiso ([ADR-011](docs/adr/ADR-011-nombre-y-marca.md)). Si algún día se abre algo, se dirá aquí qué y con qué licencia.
- **El servidor de sincronización** se prevé en el mismo monorepo que Flutter/Rust, según [ADR-010](docs/adr/ADR-010-monorepo-go-supabase.md). Su código local aún no está integrado en main. Esta decisión sustituye el repositorio separado de las revisiones anteriores de ADR-006/007; no modifica [LICENSE](LICENSE) ni determina automáticamente licencia, visibilidad o publicación del servidor. Conciliar esos puntos con revisión legal antes de publicar código.
- **Contribuciones:** no se aceptan contribuciones de código de fuera; sí issues y avisos de seguridad ([CONTRIBUTING](CONTRIBUTING.md)).
- **Dependencias del cliente:** solo licencias permisivas (Apache-2.0, MIT, BSD, ISC, Zlib, Unicode, Unlicense) y MPL-2.0 con inventario. Las licencias GPL y AGPL no se admiten: obligarían a publicar el cliente entero con la misma licencia. `cargo-deny` lo comprueba en la CI (`core/deny.toml`).
- **Fuentes incluidas:** SIL Open Font License 1.1, en `app/assets/fonts` con su licencia al lado. Se listan en [NOTICE](NOTICE).
- **Componentes de terceros:** conservan sus licencias, que están en [NOTICE](NOTICE) y en el archivo de licencia de cada uno (por ejemplo, `app/rust_builder/cargokit/LICENSE`).
- **Marca:** «Vaelik» y sus logotipos no se licencian.
