import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:analyzer/file_system/file_system.dart' show ResourceProvider;
import 'package:analyzer/file_system/overlay_file_system.dart';
import 'package:analyzer/file_system/physical_file_system.dart';
import 'package:analyzer/src/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/src/dart/analysis/byte_store.dart';
import 'package:analyzer/src/dart/analysis/driver.dart';
import 'package:analyzer/src/dart/analysis/driver_based_analysis_context.dart';
import 'package:analyzer/src/dart/analysis/file_byte_store.dart';
import 'package:crypto/crypto.dart';

var _storeSequence = 0;
final _batchNamespace = Object();
final _sharedPool = Object();

class _SharedAnalysisPool {
  final collections = <(String, String, bool), AnalysisContextCollectionImpl>{};

  Future<void> disposeAll() async {
    final active = collections.values.toList();
    collections.clear();
    for (final collection in active) {
      await collection.dispose();
    }
  }
}

/// Non-disposing handle for a batch-pooled [AnalysisContextCollectionImpl].
/// Individual rules still call [dispose] in their `finally` blocks, while
/// [withSharedAnalysisSummaries] owns the underlying driver lifetime.
class _PooledAnalysisContextCollection
    implements AnalysisContextCollectionImpl {
  _PooledAnalysisContextCollection(this._delegate);

  final AnalysisContextCollectionImpl _delegate;

  @override
  ResourceProvider get resourceProvider => _delegate.resourceProvider;

  @override
  OwnedFiles get ownedFiles => _delegate.ownedFiles;

  @override
  AnalysisDriverScheduler get scheduler => _delegate.scheduler;

  @override
  set scheduler(AnalysisDriverScheduler value) => _delegate.scheduler = value;

  @override
  List<DriverBasedAnalysisContext> get contexts => _delegate.contexts;

  @override
  DriverBasedAnalysisContext contextFor(String path) =>
      _delegate.contextFor(path);

  @override
  Future<void> dispose({bool forTesting = false}) async {}
}

bool _allPathsWithinRoot(String root, List<String> includedPaths) {
  final sep = Platform.pathSeparator;
  final prefix = root.endsWith(sep) ? root : '$root$sep';
  return includedPaths.isNotEmpty &&
      includedPaths.every((p) => p == root || p.startsWith(prefix));
}

/// Share analyzer summaries and live analysis contexts within one read-only
/// source-linter batch, never rule results. The analyzer still validates
/// source, dependency and option changes per read, and pooled drivers are
/// disposed when the batch completes.
Future<T> withSharedAnalysisSummaries<T>(Future<T> Function() action) async {
  if (Zone.current[_sharedPool] is _SharedAnalysisPool) {
    return action();
  }
  final pool = _SharedAnalysisPool();
  try {
    return await runZoned(
      action,
      zoneValues: {_batchNamespace: 'commit-batch', _sharedPool: pool},
    );
  } finally {
    await pool.disposeAll();
  }
}

/// Standard analyzer summary storage, never rule results. Source, dependency,
/// language/options and summary-version validation remain analyzer-owned.
/// SDK experiments are applied only for guards that explicitly require them;
/// other callers retain the checkout's discovered analysis options unchanged.
/// The installed analyzer's public collection API has no byteStore parameter.
AnalysisContextCollectionImpl semanticContextCollection({
  required String root,
  required String sdk,
  required List<String> includedPaths,
  required String cacheNamespace,
  bool enableSdkExperiments = true,
}) {
  root = Directory(root).resolveSymbolicLinksSync();
  final resolvedSdk = Directory(sdk).resolveSymbolicLinksSync();
  final pool = Zone.current[_sharedPool] as _SharedAnalysisPool?;
  final canPool = pool != null && _allPathsWithinRoot(root, includedPaths);
  final poolKey = (root, resolvedSdk, enableSdkExperiments);
  if (canPool) {
    final existing = pool.collections[poolKey];
    if (existing != null) {
      return _PooledAnalysisContextCollection(existing);
    }
  }
  final config = File('$root/.dart_tool/package_config.json');
  final binding = sha256.convert(
    utf8.encode(
      jsonEncode([
        root,
        enableSdkExperiments,
        resolvedSdk,
        File('$resolvedSdk/version').readAsStringSync(),
        File('$resolvedSdk/lib/libraries.json').readAsStringSync(),
        config.existsSync() ? config.readAsStringSync() : null,
        if (File('$root/analysis_options.yaml').existsSync())
          File('$root/analysis_options.yaml').readAsStringSync(),
      ]),
    ),
  );
  // Independent production guards inspect the same checkout during complete
  // host verification. Share only analyzer-validated summaries for that root;
  // fixture roots retain their individual namespaces and mutation controls.
  final commands = Platform.environment['WING_TEST_ARCHITECTURE_COMMANDS'];
  final productionBatch =
      commands != null &&
      (jsonDecode(File(commands).readAsStringSync()) as Map)['root'] == root;
  final namespace =
      Zone.current[_batchNamespace] ??
      (productionBatch ? 'commit-batch' : cacheNamespace);
  final cache = Directory('$root/.dart_tool/architecture/$namespace/$binding');
  cache.createSync(recursive: true);
  // The pinned analyzer ignores collection enabledExperiments when discovering
  // options normally. Preserve that discovery and all physical options bytes.
  final provider = OverlayResourceProvider(PhysicalResourceProvider.INSTANCE);
  final optionsPath = '$root/analysis_options.yaml';
  var options = File(optionsPath).existsSync()
      ? File(optionsPath).readAsStringSync()
      : '';
  if (enableSdkExperiments && options.contains('enable-experiment:')) {
    throw const FormatException('Explicit experiment review required');
  }
  const header = 'analyzer:\n';
  const flags = '  enable-experiment:\n    - private-named-parameters\n';
  if (enableSdkExperiments && options.startsWith(header)) {
    options = '$header$flags${options.substring(header.length)}';
  } else if (enableSdkExperiments && options.contains('\n$header')) {
    options = options.replaceFirst('\n$header', '\n$header$flags');
  } else if (enableSdkExperiments) {
    options = '$options\n$header$flags';
  }
  provider.setOverlay(optionsPath, content: options, modificationStamp: 0);
  final diskStore = SynchronousSummaryByteStore(
    cache.path,
    tempNameSuffix: '$pid-${Isolate.current.hashCode}-${_storeSequence++}',
  );
  final collection = AnalysisContextCollectionImpl(
    includedPaths: canPool ? [root] : includedPaths,
    resourceProvider: provider,
    sdkPath: resolvedSdk,
    byteStore: diskStore,
  );
  if (canPool) {
    pool.collections[poolKey] = collection;
    return _PooledAnalysisContextCollection(collection);
  }
  return collection;
}

/// FileByteStore queues writes beyond context disposal. Fixture roots must be
/// deletable immediately after disposal, so complete each atomic write here.
/// The SDK's reader/validator still own the on-disk summary format.
class SynchronousSummaryByteStore implements ByteStore {
  SynchronousSummaryByteStore(this.path, {required this.tempNameSuffix})
    : reader = FileByteStore(path);

  final String path;
  final String tempNameSuffix;
  final FileByteStore reader;
  final validator = FileByteStoreValidator();

  @override
  Uint8List? get(String key) => reader.get(key);

  @override
  Uint8List putGet(String key, Uint8List bytes) {
    // These are the SDK store's accepted sharded keys.
    if (key.length <= 2 || key[0] == '.' || key[1] == '.') return bytes;
    final shard = Directory('$path/${key.substring(0, 2)}');
    shard.createSync(recursive: true);
    final temporary = File('$path/$key-temp-$tempNameSuffix');
    try {
      temporary.writeAsBytesSync(validator.wrapData(bytes));
      temporary.renameSync('${shard.path}/$key');
    } finally {
      if (temporary.existsSync()) temporary.deleteSync();
    }
    return bytes;
  }

  @override
  void release(Iterable<String> keys) => reader.release(keys);
}
