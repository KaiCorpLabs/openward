// Interactive design review for future Vaelik accounts. This file is
// reachable from tool/vigia_preview.dart and its widget tests only. All
// values are static labels. No input, network, storage or platform calls.
import 'package:flutter/material.dart';
import 'package:vaelik/l10n/l10n.dart';
import 'package:vaelik/ui/tokens.dart';
import 'package:vaelik/ui/vigia_controls.dart';
import 'package:vaelik/window/vigia_entry.dart';

Widget accountPreview(BuildContext context) => const _Preview();

enum _Step {
  local,
  signIn,
  register,
  verify,
  recover,
  reset,
  devices,
  authorize,
  plan,
  syncing,
  paused,
  unlink,
}

class _Preview extends StatefulWidget {
  const _Preview();
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  static const email = 'alex@example.com';
  _Step step = _Step.local;
  bool trusted = false;
  bool subscribed = false;
  bool paused = false;

  void go(_Step next) => setState(() => step = next);

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final ow = context.ow;
    final c = ow.colors;
    String copy(String es, String en) =>
        l.localeName.startsWith('es') ? es : en;
    void close() => Navigator.of(context).pop();
    final create = copy('Crear cuenta', 'Create account');
    final login = copy('Iniciar sesión', 'Sign in');
    final device = copy('Este equipo', 'This computer');
    final primary = copy('Equipo principal', 'Main device');
    final access = copy('Contraseña de la cuenta', 'Account password');
    final local = copy('Usar en local', 'Use locally');
    final authorized = copy('Autorizado', 'Authorized');
    final simulate = copy('Simular aprobación', 'Simulate approval');
    final otp = copy('Abrir el enlace de ejemplo', 'Open the sample link');
    final (title, description, back) = switch (step) {
      _Step.local => (
        copy('Vaelik en tus equipos', 'Vaelik on your devices'),
        copy(
          'Para usar Sync necesitas una cuenta de Vaelik. Puedes seguir usando todas las herramientas locales sin registrarte.',
          'Sync needs a Vaelik account. All local tools are available without signing up.',
        ),
        null,
      ),
      _Step.signIn => (
        login,
        copy(
          'Usa tu cuenta de Vaelik. La contraseña del vault se utiliza por separado.',
          'Use your Vaelik account. The vault uses a separate password.',
        ),
        _Step.local,
      ),
      _Step.register => (
        create,
        copy(
          'Elige una contraseña exclusiva para tu cuenta de Vaelik. No uses la del vault.',
          'Choose a unique password for your Vaelik account. Keep it separate from your vault password.',
        ),
        _Step.local,
      ),
      _Step.verify => (
        copy('Verifica tu correo', 'Verify your email'),
        copy(
          'Abre el enlace de verificación de Vaelik para confirmar esta dirección.',
          'Open the Vaelik verification link to confirm this address.',
        ),
        _Step.register,
      ),
      _Step.recover => (
        copy('Recuperar la cuenta', 'Recover your account'),
        copy(
          'Usa el correo de tu cuenta de Vaelik. Recuperar el acceso a la cuenta no desbloquea el vault ni autoriza equipos.',
          'Use your Vaelik account email. Account recovery does not unlock the vault or authorize devices.',
        ),
        _Step.signIn,
      ),
      _Step.reset => (
        copy('Nueva contraseña', 'New password'),
        copy(
          'Al terminar podrás iniciar sesión de nuevo. Tu contraseña maestra y tu kit seguirán igual.',
          'You can sign in again when you finish. Your master password and recovery kit stay the same.',
        ),
        _Step.recover,
      ),
      _Step.devices => (
        copy('Cuenta y dispositivos', 'Account and devices'),
        copy(
          'Tu cuenta identifica quién eres. El acceso de cada equipo se aprueba por separado.',
          'Your account identifies you. Access is approved separately for each device.',
        ),
        null,
      ),
      _Step.authorize => (
        copy('Autorizar este equipo', 'Authorize this computer'),
        copy(
          'Revisa la solicitud en tu equipo principal. Comprueba que se trata del dispositivo que quieres añadir antes de aprobarlo.',
          'Review the request on your main device. Check that it is the device you intend to add before approving it.',
        ),
        _Step.devices,
      ),
      _Step.plan => (
        copy('Activar Vaelik Sync', 'Enable Vaelik Sync'),
        copy(
          'Este equipo ya tiene autorización. La sincronización requiere un plan activo. En esta demo no se contrata nada.',
          'This computer is authorized. Sync requires an active plan. This demo makes no purchase.',
        ),
        _Step.devices,
      ),
      _Step.syncing => (
        copy('Sync al día', 'Sync is up to date'),
        copy(
          'Vista de ejemplo con dos equipos autorizados. No se ha transferido ningún dato.',
          'A sample with two authorized devices. No data has been transferred.',
        ),
        _Step.devices,
      ),
      _Step.paused => (
        copy('Sync en pausa', 'Sync paused'),
        copy(
          'Puedes seguir trabajando con los datos locales. Los cambios quedan pendientes en este equipo.',
          'You can keep working with local data. Changes remain pending on this computer.',
        ),
        _Step.devices,
      ),
      _Step.unlink => (
        copy('Retirar este equipo', 'Remove this computer'),
        copy(
          'Se dejarán de enviar y recibir cambios en este equipo. Las copias locales existentes se conservan.',
          'This computer will stop sending or receiving changes. Existing local copies remain.',
        ),
        _Step.devices,
      ),
    };
    Widget action(
      String id,
      String name,
      VoidCallback onPressed, {
      Glyph? icon,
      VigiaTone tone = VigiaTone.primary,
    }) => Padding(
      padding: const EdgeInsets.only(top: OwSpace.s5),
      child: VigiaButton(
        name,
        key: ValueKey('account.$id'),
        wrap: true,
        icon: icon,
        tone: tone,
        onPressed: onPressed,
      ),
    );
    Widget line(
      Glyph icon,
      String label,
      String value, {
      bool accent = false,
    }) => Container(
      margin: const EdgeInsets.only(bottom: OwSpace.s4),
      padding: const EdgeInsets.all(OwSpace.s7),
      decoration: BoxDecoration(
        color: c.raised,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(ow.shape.control),
      ),
      child: Row(
        children: [
          VigiaIcon(
            icon,
            color: accent ? c.accentText : c.textMuted,
            size: OwSpace.s10,
          ),
          const SizedBox(width: OwSpace.s6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(fontSize: OwText.small, color: c.textMuted),
                ),
                const SizedBox(height: OwSpace.s1),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: OwText.lead,
                    fontWeight: OwWeight.medium,
                    color: accent ? c.accentText : c.text,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    final sample = line(
      Glyph.userRound,
      copy('Correo electrónico', 'Email address'),
      email,
    );
    final pass = line(Glyph.lockKeyhole, access, '••••••••••••••');
    final status = paused ? _Step.paused : _Step.syncing;
    final detail = !trusted
        ? copy('Pendiente', 'Pending')
        : !subscribed
        ? authorized
        : paused
        ? copy('Sync en pausa', 'Sync paused')
        : copy('Sync activo', 'Sync active');
    final screen = Column(
      key: ValueKey('account.view.${step.name}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(liveRegion: true, child: VigiaHeading(title)),
        const SizedBox(height: OwSpace.s5),
        Text(
          description,
          style: TextStyle(
            color: c.textMuted,
            fontSize: OwText.lead,
            height: 1.45,
          ),
        ),
        const SizedBox(height: OwSpace.s10),
        ...switch (step) {
          _Step.local => [
            line(
              Glyph.hardDrive,
              'Community',
              copy('Sin cuenta · Sin conexión', 'No account · Offline'),
              accent: true,
            ),
            line(
              Glyph.cloud,
              'Vaelik Sync',
              copy('Cuenta y plan de Sync', 'Account and Sync plan'),
            ),
            action(
              'create',
              create,
              () => go(_Step.register),
              icon: Glyph.plus,
            ),
            action(
              'login',
              login,
              () => go(_Step.signIn),
              tone: VigiaTone.outline,
            ),
            action('local', local, close, tone: VigiaTone.link),
          ],
          _Step.register => [
            sample,
            pass,
            action('register', create, () => go(_Step.verify)),
            action(
              'existing',
              login,
              () => go(_Step.signIn),
              tone: VigiaTone.link,
            ),
          ],
          _Step.verify => [
            sample,
            action(
              'verify',
              otp,
              () => go(_Step.devices),
              icon: Glyph.badgeCheck,
            ),
            action(
              'change',
              copy('Cambiar dirección', 'Change address'),
              () => go(_Step.register),
              tone: VigiaTone.link,
            ),
          ],
          _Step.signIn => [
            sample,
            pass,
            action('access', login, () => go(_Step.devices)),
            action(
              'recover',
              copy('He olvidado la contraseña', 'Forgot your password?'),
              () => go(_Step.recover),
              tone: VigiaTone.link,
            ),
          ],
          _Step.recover => [
            sample,
            action(
              'link',
              otp,
              () => go(_Step.reset),
              icon: Glyph.arrowUpRight,
            ),
          ],
          _Step.reset => [
            pass,
            action(
              'reset',
              copy('Cambiar contraseña', 'Change password'),
              () => go(_Step.signIn),
            ),
          ],
          _Step.devices => [
            sample,
            line(Glyph.monitor, primary, authorized, accent: true),
            line(Glyph.laptop, device, detail, accent: trusted),
            if (!trusted)
              action(
                'enroll',
                copy('Solicitar autorización', 'Request authorization'),
                () => go(_Step.authorize),
              )
            else ...[
              action(
                'sync',
                subscribed
                    ? copy('Ver Sync', 'View Sync')
                    : copy('Ver plan de Sync', 'View Sync plan'),
                () => go(subscribed ? status : _Step.plan),
                icon: Glyph.cloud,
              ),
              action(
                'unlink',
                copy('Retirar este equipo', 'Remove this computer'),
                () => go(_Step.unlink),
                tone: VigiaTone.outline,
              ),
            ],
            action(
              'logout',
              copy('Cerrar sesión', 'Sign out'),
              () {
                trusted = false;
                subscribed = false;
                paused = false;
                go(_Step.local);
              },
              icon: Glyph.logOut,
              tone: VigiaTone.link,
            ),
          ],
          _Step.authorize => [
            line(
              Glyph.monitor,
              primary,
              copy('Esperando aprobación', 'Awaiting approval'),
            ),
            line(
              Glyph.laptop,
              device,
              copy('Acceso pendiente', 'Access pending'),
            ),
            action('approve', simulate, () {
              trusted = true;
              go(_Step.devices);
            }, icon: Glyph.shieldCheck),
            action(
              'deny',
              copy('Rechazar solicitud', 'Deny request'),
              () => go(_Step.devices),
              tone: VigiaTone.outline,
            ),
          ],
          _Step.plan => [
            line(
              Glyph.cloud,
              'Vaelik Sync',
              copy('Plan de ejemplo', 'Sample plan'),
            ),
            action(
              'activate',
              copy('Simular plan activo', 'Simulate an active plan'),
              () {
                subscribed = true;
                paused = false;
                go(_Step.syncing);
              },
            ),
            action('local', local, close, tone: VigiaTone.link),
          ],
          _Step.syncing || _Step.paused => [
            line(Glyph.monitor, primary, authorized, accent: true),
            line(Glyph.laptop, device, detail, accent: !paused),
            action(
              'toggle',
              paused
                  ? copy('Reanudar Sync', 'Resume Sync')
                  : copy('Pausar Sync', 'Pause Sync'),
              () {
                paused = !paused;
                go(paused ? _Step.paused : _Step.syncing);
              },
              icon: paused ? Glyph.refreshCw : Glyph.cloudOff,
            ),
            action(
              'devices',
              copy('Gestionar equipos', 'Manage devices'),
              () => go(_Step.devices),
              tone: VigiaTone.outline,
            ),
          ],
          _Step.unlink => [
            line(Glyph.laptop, device, detail),
            action('cancel', l.cancel, () => go(_Step.devices)),
            action('remove', copy('Simular retirada', 'Simulate removal'), () {
              trusted = false;
              go(_Step.devices);
            }, tone: VigiaTone.outline),
          ],
        },
      ],
    );
    return Dialog(
      insetPadding: const EdgeInsets.all(OwSpace.s8),
      clipBehavior: Clip.antiAlias,
      backgroundColor: c.window,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: c.outline),
        borderRadius: BorderRadius.circular(ow.shape.radiusLarge),
      ),
      child: SizedBox(
        width: 1000,
        height: 724,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: OwSpace.s6,
                vertical: OwSpace.s4,
              ),
              child: Row(
                children: [
                  if (back != null)
                    VigiaAction(
                      Glyph.arrowLeft,
                      l.back,
                      key: const ValueKey('account.back'),
                      onPressed: () => go(back),
                    )
                  else
                    VigiaIcon(Glyph.cloud, color: c.accentText),
                  const SizedBox(width: OwSpace.s5),
                  Expanded(
                    child: Text(
                      copy(
                        'Demo de cuenta · Datos ficticios, sin conexión ni correos reales',
                        'Account preview · Sample data, offline, no emails sent',
                      ),
                      style: TextStyle(
                        color: c.textMuted,
                        fontSize: OwText.body,
                      ),
                    ),
                  ),
                  VigiaAction(
                    Glyph.x,
                    l.close,
                    key: const ValueKey('account.close'),
                    onPressed: close,
                  ),
                ],
              ),
            ),
            Divider(height: OwSpace.hair, color: c.border),
            Expanded(
              child: VigiaEntry(
                topBar: false,
                scrollKey: ValueKey(step),
                body: screen,
                width: 422,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
