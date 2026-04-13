import 'dart:io';

import 'package:pdfreadr/app/bootstrap.dart';
import 'package:pdfreadr/core/services/windows_single_instance_service.dart';

Future<void> main(List<String> args) async {
  final singleInstanceResult = await WindowsSingleInstanceService.initialize(
    launchArguments: args,
  );
  if (!singleInstanceResult.isPrimaryInstance) {
    exit(0);
  }
  await bootstrap(
    launchArguments: singleInstanceResult.launchArguments,
    windowsSingleInstanceService: singleInstanceResult.service,
  );
}
