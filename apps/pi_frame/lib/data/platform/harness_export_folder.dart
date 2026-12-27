import 'dart:io';

/// Where a harness run puts what it would have saved or copied: inside the run's own home folder.
String harnessExportFolder() {
  final env = Platform.environment;
  final folder = Directory('${env[Platform.isWindows ? 'USERPROFILE' : 'HOME']}/.piframe/exports')
    ..createSync(recursive: true);
  return folder.path;
}
