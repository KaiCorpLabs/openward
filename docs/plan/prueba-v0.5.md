# Guía de pruebas · 0.5.0-beta.1

Candidata build 41. Es la primera versión con el nombre Vaelik: lo que hay que probar es que
los datos pasan y que el sistema la trata bien como una app nueva. Lo demás no ha cambiado
desde la 0.4.0-beta.10, y sus pruebas siguen en la [guía de la 0.4](prueba-v0.4.md), con las
[puertas humanas pendientes](prueba-v0.4.md#puertas-humanas-pendientes).

Registrar sistema, arquitectura, versión, commit y enlace de la CI del paquete. Las pruebas
automáticas no acreditan uso humano ni autenticación física. No adjuntar perfiles,
contraseñas, kits, claves privadas ni registros a una issue.

## Antes de empezar

1. Con OpenWard 0.4.0-beta.10, anotar cuántos hosts, grupos, identidades, claves, túneles y
   snippets hay, y guardar aparte una copia de su carpeta de datos.
2. Instalar Vaelik sin abrirla. En macOS, con `brew install --cask hesperialabs/tap/vaelik`;
   `brew list --cask --versions vaelik` tiene que decir `0.5.0-beta.1`.

## Pasar los datos

Los pasos son los de las [notas](../notas/v0.5.md#pasa-tus-datos). Seguirlos tal como están
escritos: también se prueba que se entiendan.

- **Sin cifrar,** en macOS, Linux y Windows. En Vaelik están los mismos hosts, grupos,
  identidades, claves, túneles, snippets, ajustes, historial, recientes y grabaciones. Una
  grabación se reproduce. No vuelve a preguntar cómo proteger el vault. OpenWard se abre
  después con todo lo suyo.
- **La orden de copiar, dos veces.** La segunda no cambia nada.
- **Una sesión persistente** que se quedó abierta en un servidor desde OpenWard: Vaelik la
  recupera con lo que estaba en marcha, y al cerrar su pestaña termina en el servidor.
- **Cifrado,** con el JSON. Los recuentos coinciden y se conecta con una clave que estaba
  guardada en el vault. El historial y las grabaciones empiezan vacíos. Si antes se copió
  solo `settings.json`, el tema y los atajos son los de siempre y sale igualmente **Protege tu
  vault**.
- **Abrir con Vaelik lo que cifró OpenWard.** Con una copia de la carpeta cifrada en
  `VAELIK_DATA`, y eligiendo un `.owvault` al restaurar: en los dos casos dice que es de
  OpenWard y qué hacer, y no cambia ningún archivo.

## La app en cada sistema

- **Carpeta de datos.** Al abrir Vaelik sin haber copiado nada, crea la suya:
  `~/Library/Application Support/com.hesperialabs.vaelik` en macOS,
  `~/.local/share/com.hesperialabs.vaelik` en Linux y `%APPDATA%\Hesperia Labs\Vaelik` en
  Windows. En Windows es la primera vez que se comprueba.
- **Icono y nombre.** En el Dock, la barra de tareas, el menú de aplicaciones y las
  propiedades del ejecutable, también en tamaño pequeño y en claro y oscuro.
- **Permisos en macOS.** «Abrir igualmente» la primera vez, y la pregunta de la red local al
  conectar a un equipo de casa. Con ella denegada, la conexión dice por qué falla.
- **Touch ID y Windows Hello.** Activarlo en **Ajustes → Seguridad**, bloquear, desbloquear y
  cancelar. Reiniciar la app y repetir.
- **Clave en el Secure Enclave.** Los pasos de la
  [guía de la 0.4](prueba-v0.4.md#claves-ssh-en-secure-enclave-macos-33). Una que se hizo con
  OpenWard sale como de otro equipo, un host que la use puede no conectar mientras siga
  elegida, y borrarla en Vaelik no la borra del llavero.
- **Las dos apps abiertas a la vez,** cada una con sus datos: ninguna ve ni bloquea a la otra.

## El logo

- Sin hosts, el lobo sale en la pantalla de Hosts. Al conectar, en la tarjeta de un panel que
  ocupa toda la ventana, y no en uno dividido. Con el vault bloqueado, en su pantalla.
- El símbolo del inicio, de la bienvenida y de **Acerca de** toma el color del tema.
