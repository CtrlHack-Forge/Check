import 'package:flutter/material.dart';

import '../config/site_config.dart';
import '../theme/app_theme.dart';
import '../utils/open_site.dart';

/// `/comprar`: la compra vive en el sitio web, así que esta ruta solo lleva allí
/// y conserva el evento de los enlaces antiguos (`/comprar?evento=<id>`). Muestra
/// la dirección por si la redirección no ocurre.
class BuyerRedirectScreen extends StatefulWidget {
  const BuyerRedirectScreen({super.key, this.eventId, this.open = openSite});

  final String? eventId;
  final bool Function(Uri uri) open;

  @override
  State<BuyerRedirectScreen> createState() => _BuyerRedirectScreenState();
}

class _BuyerRedirectScreenState extends State<BuyerRedirectScreen> {
  late final Uri _uri = buyerSiteUri(widget.eventId);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.open(_uri));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.bgPrimary,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.s6),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Las entradas se compran en el sitio de CHECK',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textPrimary, fontSize: AppTextSize.h2, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: AppSpacing.s3),
                  const Text(
                    'Si no se abre solo, entra a esta dirección:',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.textSecondary, fontSize: AppTextSize.body),
                  ),
                  const SizedBox(height: AppSpacing.s3),
                  SelectableText(
                    _uri.toString(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColors.textPrimary, fontSize: AppTextSize.body),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
