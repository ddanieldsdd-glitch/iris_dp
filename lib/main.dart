import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/access/app_access_gate.dart';
import 'core/database/database_provider.dart';
import 'core/database/schema_guard.dart';
import 'core/navigation/route_observer.dart';
import 'core/settings/app_prefs.dart';
import 'core/cloud/cloud_providers.dart';
import 'core/cloud/connectivity_gate.dart';
import 'core/storage/app_lifecycle_persistence.dart';
import 'core/storage/app_storage_config.dart';
import 'core/storage/storage_relocation_gate.dart';
import 'core/sync/auto_sync_scheduler.dart';
import 'core/sync/media_sync_binder.dart';
import 'core/theme/app_theme.dart';
import 'core/update/app_update_gate.dart';
import 'core/update/device_update_host.dart';
import 'core/widgets/app_background.dart';
import 'core/widgets/app_splash_screen.dart';
import 'features/scan_jobs/scan_jobs_host.dart';
import 'features/onboarding/auth_required_banner.dart';
import 'features/onboarding/onboarding_gate.dart';
import 'features/projects/projects_screen.dart';
import 'core/utils/error_log.dart';
import 'shared/annotations/brushes/auto_import.dart';
import 'core/notifications/rental_reminders_host.dart';

Future<void> _bootstrapApp(ProviderContainer container) async {
  await AppStorageConfig.ensureLoaded();
  await AppPrefs.ensureLoaded();
  // La base se abre y se actualiza aquí, con el logo, sin nadie más usándola.
  // En la primera instalación aún no se ha elegido dónde va: no se abre.
  if (AppStorageConfig.isConfigured) {
    await SchemaGuard.ensure(container.read(databaseProvider));
  }
  await initializeCloud();
  // Pinceles, papeles y paletas dejados en Documents/Importar: en segundo
  // plano, sin retrasar el arranque.
  unawaited(AutoImport.run());
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ErrorLog.install();
  final container = ProviderContainer();
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: IrisDPApp(bootstrap: _bootstrapApp(container)),
    ),
  );
}

class IrisDPApp extends StatelessWidget {
  /// El arranque se lanza una sola vez, en `main`: si se creara en `build`,
  /// cada reconstrucción lo repetiría.
  final Future<void> bootstrap;

  const IrisDPApp({super.key, required this.bootstrap});

  @override
  Widget build(BuildContext context) {
    // Solo tema oscuro: el claro se quitó (2026-10-15).
    return MaterialApp(
      title: 'IRIS',
      theme: AppTheme.dark,
      debugShowCheckedModeBanner: false,
      navigatorObservers: [routeObserver],
      home: AppSplashScreen(
        bootstrap: bootstrap,
        child: AppLifecyclePersistence(
          child: AppBackground(
            child: StorageRelocationGate(
              child: ConnectivityGate(
                child: AppAccessGate(
                  child: AutoSyncScheduler(
                    child: AppUpdateGate(
                      child: MediaSyncBinder(
                        child: ScanJobsHost(
                          child: RentalRemindersHost(
                            child: DeviceUpdateHost(
                              child: OnboardingGate(
                                homeContentBuilder: (_) => const Column(
                                  children: [
                                    AuthRequiredBanner(),
                                    Expanded(child: ProjectsScreen()),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
