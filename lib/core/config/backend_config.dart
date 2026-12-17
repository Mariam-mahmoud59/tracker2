/// Backend endpoints for the Cloudflare Worker alternative.
///
/// Set [workerBaseUrl] to your deployed Worker URL (for example
/// `https://classtrack-worker.<subdomain>.workers.dev`). Leave empty to keep
/// using the legacy Firebase direct/client behavior where still available.
///
/// Do NOT put secrets here. Only public base URLs belong in the app.
class BackendConfig {
  const BackendConfig._();

  /// Example: 'https://classtrack-worker.example.workers.dev'
  /// Empty means "not configured" (Worker calls will fail with a clear message).
  static const String workerBaseUrl = String.fromEnvironment(
    'WORKER_BASE_URL',
    defaultValue: '',
  );

  static bool get hasWorker => workerBaseUrl.trim().isNotEmpty;
}
