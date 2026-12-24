import 'app/bootstrap.dart';
import 'config/app_config.dart';

export 'app/app.dart';
export 'app/bootstrap.dart';
export 'ui/disclaimer/community_disclaimer.dart';
export 'ui/shell/root_shell.dart';

/// Open-build entry point: boots with the default no-op metadata seam.
/// `OSB_CHANNEL` selects the distribution channel (see [AppConfig.forChannel]);
/// unset, this is exactly the build it always was.
Future<void> main() => bootstrap(
  config: AppConfig.forChannel(const String.fromEnvironment('OSB_CHANNEL')),
);
