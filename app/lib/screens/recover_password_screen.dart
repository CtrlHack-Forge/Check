import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/auth_service.dart';
import '../services/errors.dart';
import '../services/mfa_service.dart';
import '../theme/app_theme.dart';
import '../widgets/auth_scaffold.dart';

/// Pide el enlace para cambiar la contraseña. Nunca dice si el correo tiene cuenta.
class RecoverPasswordScreen extends StatefulWidget {
  const RecoverPasswordScreen({super.key, this.email = '', this.request});

  final String email;

  /// Inyectable para pruebas; por defecto usa [AuthService].
  final Future<void> Function(String email)? request;

  @override
  State<RecoverPasswordScreen> createState() => _RecoverPasswordScreenState();
}

class _RecoverPasswordScreenState extends State<RecoverPasswordScreen> {
  late final _email = TextEditingController(text: widget.email);
  Timer? _timer;
  int _wait = 0;
  bool _sending = false;
  String? _sentTo;
  String? _error;

  @override
  void dispose() {
    _timer?.cancel();
    _email.dispose();
    super.dispose();
  }

  void _startWait(int seconds) {
    _timer?.cancel();
    setState(() => _wait = seconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      setState(() => _wait--);
      if (_wait <= 0) t.cancel();
    });
  }

  Future<void> _send() async {
    if (_sending || _wait > 0) return;
    final email = _email.text.trim();
    if (!AuthService.looksLikeEmail(email)) {
      setState(() => _error = 'Escribe un correo válido.');
      return;
    }
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      await (widget.request ?? AuthService.requestPasswordReset)(email);
      if (!mounted) return;
      setState(() => _sentTo = email);
      _startWait(60);
    } catch (e) {
      if (!mounted) return;
      final wait = AuthService.retryAfterSeconds(e);
      if (wait != null) _startWait(wait);
      setState(() => _error = friendlyError(e));
    }
    if (mounted) setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    return AuthScaffold(
      title: 'Recupera tu contraseña',
      subtitle: 'Te enviaremos un enlace para crear una nueva',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _email,
            enabled: !_sending,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.email],
            style: const TextStyle(color: AppColors.textPrimary),
            decoration: const InputDecoration(labelText: 'Correo electrónico', hintText: 'tu@local.com'),
            onSubmitted: (_) => _send(),
          ),
          if (_sentTo != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.s3),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  'Si $_sentTo tiene una cuenta, recibirá un enlace. Ábrelo en este mismo navegador y revisa también la carpeta de spam.',
                  style: const TextStyle(color: AppColors.accentPrimary, fontSize: AppTextSize.body),
                ),
              ),
            ),
          AuthError(_error),
          const SizedBox(height: AppSpacing.s4),
          AuthSubmit(
            label: _wait > 0 ? 'Enviar otra vez en ${_wait}s' : (_sentTo == null ? 'Enviar enlace' : 'Enviar otra vez'),
            loading: _sending,
            onPressed: _wait > 0 ? null : _send,
          ),
          const SizedBox(height: AppSpacing.s3),
          const Text(
            'Si eres del staff, el administrador de tu local también puede cambiarla.',
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textSecondary, fontSize: AppTextSize.caption),
          ),
          Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Volver a iniciar sesión'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Contraseña nueva, tras abrir el enlace del correo. Al guardarla se cierran todas
/// las sesiones y se entra con la nueva.
class NewPasswordScreen extends StatefulWidget {
  const NewPasswordScreen({super.key, this.mfa = const MfaService(), this.save, this.cancel});

  final MfaService mfa;

  /// Inyectables para pruebas; por defecto usan [AuthService].
  final Future<void> Function(String password)? save;
  final Future<void> Function()? cancel;

  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  final _form = GlobalKey<FormState>();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  final _code = TextEditingController();

  /// Con segundo factor, el servidor lo exige para cambiar la contraseña.
  String? _factorId;
  bool _verified = false;
  bool _loading = true;
  bool _hidden = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _prepare() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final id = await widget.mfa.verifiedFactorId();
      if (mounted) setState(() => _factorId = id);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final factor = _factorId;
      if (factor != null && !_verified) {
        await widget.mfa.verify(factor, _code.text.trim());
        _verified = true;
      }
      await (widget.save ?? AuthService.changePassword)(_password.text);
    } catch (e) {
      if (mounted) setState(() => _error = friendlyError(e));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final hide = IconButton(
      tooltip: _hidden ? 'Mostrar contraseña' : 'Ocultar contraseña',
      icon: Icon(_hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined, color: AppColors.textSecondary),
      onPressed: () => setState(() => _hidden = !_hidden),
    );
    return AuthScaffold(
      title: 'Crea una contraseña nueva',
      subtitle: 'Se cerrarán las sesiones abiertas y entrarás con la nueva',
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_loading)
              const Center(child: CircularProgressIndicator(color: AppColors.accentPrimary))
            else ...[
              TextFormField(
                controller: _password,
                obscureText: _hidden,
                enabled: !_busy,
                autofillHints: const [AutofillHints.newPassword],
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: InputDecoration(labelText: 'Contraseña nueva', suffixIcon: hide),
                validator: AuthService.newPasswordProblem,
              ),
              const SizedBox(height: AppSpacing.s3),
              TextFormField(
                controller: _repeat,
                obscureText: _hidden,
                enabled: !_busy,
                style: const TextStyle(color: AppColors.textPrimary),
                decoration: const InputDecoration(labelText: 'Repite la contraseña'),
                validator: (v) => v == _password.text ? null : 'Las contraseñas no coinciden',
              ),
              if (_factorId != null && !_verified) ...[
                const SizedBox(height: AppSpacing.s3),
                TextFormField(
                  controller: _code,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: const InputDecoration(labelText: 'Código de tu autenticador (6 dígitos)'),
                  validator: (v) => v?.length == 6 ? null : 'El código tiene 6 dígitos',
                ),
              ],
              AuthError(_error),
              const SizedBox(height: AppSpacing.s4),
              AuthSubmit(label: 'Guardar contraseña', loading: _busy, onPressed: _save),
            ],
            Center(
              child: TextButton(
                onPressed: _busy ? null : () => (widget.cancel ?? AuthService.cancelRecovery)(),
                child: const Text('Cancelar'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
