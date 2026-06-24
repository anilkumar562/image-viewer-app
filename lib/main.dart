import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Image Viewer',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal),
      ),
      home: const SkuImageViewerPage(),
    );
  }
}

class SkuImageViewerPage extends StatefulWidget {
  const SkuImageViewerPage({super.key});

  @override
  State<SkuImageViewerPage> createState() => _SkuImageViewerPageState();
}

class _SkuImageViewerPageState extends State<SkuImageViewerPage> {
  static const String _apiBaseUrl = String.fromEnvironment(
    'SKU_API_BASE_URL',
    defaultValue: 'https://swaron.co.in',
  );
  static const String _skuImageRoute = '/api/sku-image';
  static const Duration _totalRequestTimeout = Duration(seconds: 6);
  static const Duration _minimumAttemptTimeout = Duration(seconds: 2);
  static const double _imageWidth = 800;
  static const double _imageHeight = 1100;
  static const double _minZoomScale = 1.0;
  static const double _maxZoomScale = 5.0;

  final TextEditingController _skuController = TextEditingController();
  final FocusNode _skuFocusNode = FocusNode();
  final TransformationController _zoomController = TransformationController();
  Timer? _scanDebounce;
  Timer? _keyboardHideTimer;

  bool _isLoading = false;
  Uint8List? _imageBytes;
  String? _statusMessage;
  String? _activeSku;

  @override
  void initState() {
    super.initState();
    _skuFocusNode.addListener(_onFocusChange);
    _requestSkuFocus();
  }

  @override
  void dispose() {
    _keyboardHideTimer?.cancel();
    _scanDebounce?.cancel();
    _zoomController.dispose();
    _skuFocusNode.removeListener(_onFocusChange);
    _skuFocusNode.dispose();
    _skuController.dispose();
    super.dispose();
  }

  void _onFocusChange() {
    if (_skuFocusNode.hasFocus) {
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    }
  }

  void _resetZoom() {
    _zoomController.value = Matrix4.identity();
  }

  void _requestSkuFocus() {
    if (!mounted) {
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      _skuFocusNode.requestFocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    });
  }

  void _hideKeyboard() {
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
  }

  void _scheduleKeyboardHide() {
    _keyboardHideTimer?.cancel();
    _keyboardHideTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) {
        _hideKeyboard();
      }
    });
  }

  void _onSkuChanged(String value) {
    _scheduleKeyboardHide();

    if (_isLoading) {
      return;
    }

    _scanDebounce?.cancel();
    _scanDebounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted || _isLoading) {
        return;
      }

      final String pendingSku = _skuController.text.trim();
      if (pendingSku.isEmpty) {
        return;
      }

      _fetchImageForSku();
    });
  }

  Future<void> _fetchImageForSku() async {
    final String sku = _skuController.text.trim();

    if (sku.isEmpty) {
      setState(() {
        _imageBytes = null;
        _activeSku = null;
        _statusMessage = 'Enter or scan a SKU first.';
      });
      return;
    }

    _skuController.clear();

    setState(() {
      _isLoading = true;
      _activeSku = sku;
      _statusMessage = null;
    });

    try {
      final List<String> skuCandidates = _buildSkuCandidates(sku);
      final Duration perAttemptTimeout = _timeoutForAttempts(
        skuCandidates.length,
      );

      http.Response? response;
      String matchedSku = sku;

      for (final String candidate in skuCandidates) {
        final Uri uri = _buildSkuImageUri(candidate);
        final http.Response candidateResponse = await http
            .get(uri, headers: <String, String>{'Accept': 'image/jpeg'})
            .timeout(perAttemptTimeout);

        response = candidateResponse;
        matchedSku = candidate;

        // Stop early for success or non-not-found responses.
        if (candidateResponse.statusCode != 404) {
          break;
        }
      }

      if (response == null) {
        throw Exception('No response from API');
      }

      final http.Response apiResponse = response;

      if (apiResponse.statusCode == 200) {
        if (!mounted) {
          return;
        }

        setState(() {
          _imageBytes = apiResponse.bodyBytes;
          _statusMessage = null;
          _activeSku = matchedSku;
        });
        _resetZoom();
        return;
      }

      final String apiError = _extractApiError(apiResponse.body);
      String message;

      if (apiResponse.statusCode == 404) {
        message = apiError.isNotEmpty ? apiError : 'SKU image not found.';
      } else if (apiResponse.statusCode == 400) {
        message = apiError.isNotEmpty ? apiError : 'Invalid SKU.';
      } else {
        message = apiError.isNotEmpty
            ? apiError
            : 'API error: HTTP ${apiResponse.statusCode}';
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _imageBytes = null;
        _statusMessage = message;
      });
    } on TimeoutException {
      if (!mounted) {
        return;
      }

      setState(() {
        _imageBytes = null;
        _statusMessage =
            'Request timed out after ${_totalRequestTimeout.inSeconds}s. '
            'Cannot reach API at $_apiBaseUrl.';
      });
    } on http.ClientException {
      if (!mounted) {
        return;
      }

      setState(() {
        _imageBytes = null;
        _statusMessage =
            'Connection failed. Verify API host/port: $_apiBaseUrl';
      });
    } catch (_) {
      if (!mounted) {
        return;
      }

      setState(() {
        _imageBytes = null;
        _statusMessage =
            'Unable to fetch preview from $_apiBaseUrl. '
            'Check API availability and network.';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
        _requestSkuFocus();
      }
    }
  }

  Uri _buildSkuImageUri(String sku) {
    final String base = _apiBaseUrl.endsWith('/')
        ? _apiBaseUrl.substring(0, _apiBaseUrl.length - 1)
        : _apiBaseUrl;

    return Uri.parse('$base$_skuImageRoute/${Uri.encodeComponent(sku)}');
  }

  Duration _timeoutForAttempts(int attemptCount) {
    final int safeAttemptCount = attemptCount <= 0 ? 1 : attemptCount;
    final int milliseconds =
        (_totalRequestTimeout.inMilliseconds / safeAttemptCount).ceil();

    final int minMs = _minimumAttemptTimeout.inMilliseconds;
    return Duration(milliseconds: milliseconds < minMs ? minMs : milliseconds);
  }

  List<String> _buildSkuCandidates(String sku) {
    final List<String> candidates = <String>[sku];
    final int lastDash = sku.lastIndexOf('-');

    if (lastDash <= 0 || lastDash >= sku.length - 1) {
      return candidates;
    }

    final String sizeSuffix = sku.substring(lastDash + 1).trim();
    final String baseSku = sku.substring(0, lastDash).trim();

    if (baseSku.isEmpty || !_isSizeSuffix(sizeSuffix)) {
      return candidates;
    }

    if (!candidates.contains(baseSku)) {
      candidates.add(baseSku);
    }

    return candidates;
  }

  bool _isSizeSuffix(String suffix) {
    final String normalized = suffix.toUpperCase();

    if (RegExp(r'^\d{1,3}$').hasMatch(normalized)) {
      return true;
    }

    return RegExp(r'^(XS|S|M|L|XL|XXL|XXXL|[2-9]XL)$').hasMatch(normalized);
  }

  String _extractApiError(String responseBody) {
    try {
      final dynamic payload = jsonDecode(responseBody);
      if (payload is Map<String, dynamic>) {
        final dynamic error = payload['error'];
        if (error is String) {
          return error;
        }
      }
    } catch (_) {
      return '';
    }
    return '';
  }

  Widget _buildPreview() {
    if (_isLoading) {
      return _buildLoadingSkeleton();
    }

    if (_imageBytes != null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (_activeSku != null)
            Text(
              'Preview for SKU: $_activeSku',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: _imageWidth / _imageHeight,
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  return InteractiveViewer(
                    transformationController: _zoomController,
                    minScale: _minZoomScale,
                    maxScale: _maxZoomScale,
                    panEnabled: true,
                    child: SizedBox(
                      width: constraints.maxWidth,
                      height: constraints.maxHeight,
                      child: Image.memory(
                        _imageBytes!,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) {
                          return const ColoredBox(
                            color: Color(0xFFECEFF1),
                            child: Center(child: Text('Image failed to load')),
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Pinch to zoom and drag to pan',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
    }

    if (_statusMessage != null) {
      return Text(
        _statusMessage!,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }

    return const Text(
      'Scan or enter a SKU to auto search.',
      textAlign: TextAlign.center,
    );
  }

  Widget _buildLoadingSkeleton() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 180,
          height: 16,
          decoration: BoxDecoration(
            color: Colors.black12,
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: _imageWidth / _imageHeight,
            child: ColoredBox(
              color: const Color(0xFFE3E8EA),
              child: Column(
                children: <Widget>[
                  Expanded(
                    child: Container(
                      margin: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFCFD8DC),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: LinearProgressIndicator(minHeight: 6),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: const Text('SKU Image Viewer'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextField(
                controller: _skuController,
                focusNode: _skuFocusNode,
                autofocus: true,
                readOnly: false,
                showCursor: true,
                autocorrect: false,
                enableSuggestions: false,
                onTap: _hideKeyboard,
                textInputAction: TextInputAction.search,
                onChanged: _onSkuChanged,
                onSubmitted: (_) => _fetchImageForSku(),
                decoration: InputDecoration(
                  labelText: 'Scan SKU',
                  hintText: 'Enter or scan product SKU',
                  prefixIcon: const Icon(Icons.qr_code_scanner),
                  suffixIcon: IconButton(
                    onPressed: _isLoading ? null : _fetchImageForSku,
                    icon: const Icon(Icons.search),
                    tooltip: 'Search SKU',
                  ),
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 16),
              Expanded(child: Center(child: _buildPreview())),
            ],
          ),
        ),
      ),
    );
  }
}
