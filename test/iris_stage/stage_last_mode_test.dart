import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:iris_dp/core/settings/app_prefs.dart';
import 'package:iris_dp/features/camera_plan/rig/stage_workspace.dart';
import 'package:iris_dp/features/iris_stage/studio/stage_layouts.dart';

/// La ficha del set abre en el último modo usado (UI.8).
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppPrefs.reloadForTest();
  });

  test('sin nada guardado, Arquitectura; luego, el último modo', () async {
    expect(StageLayouts.lastMode(), StageWorkspace.architecture);
    await StageLayouts.saveLastMode(StageWorkspace.cameraLight);
    expect(StageLayouts.lastMode(), StageWorkspace.cameraLight);
    await StageLayouts.saveLastMode(StageWorkspace.architecture);
    expect(StageLayouts.lastMode(), StageWorkspace.architecture);
  });
}
