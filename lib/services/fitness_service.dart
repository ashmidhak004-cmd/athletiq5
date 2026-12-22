import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/athlete_profile_models.dart';
import 'api_service.dart';
import 'auth_service.dart';

class FitnessService {
  FitnessService({
    AuthService? authService,
    FirebaseFirestore? firestore,
    ApiService? apiService,
  }) : _auth = authService ?? AuthService(),
       _firestoreOverride = firestore,
       _api = apiService ?? ApiService();

  final AuthService _auth;
  final FirebaseFirestore? _firestoreOverride;
  final ApiService _api;

  FirebaseFirestore get _db => _firestoreOverride ?? FirebaseFirestore.instance;

  String get backendBaseUrl => _api.baseUrl;

  static const String _athletesCollection = 'athletes';
  static const String _fitnessCollection = 'fitness_assessments';
  static const String _historySubcollection = 'history';

  String _requireUid(String requestedUid) {
    final user = _auth.currentUser;
    if (user == null) {
      throw FirebaseException(
        plugin: 'firebase_auth',
        code: 'unauthenticated',
        message: 'Please sign in again to access fitness assessments.',
      );
    }
    if (requestedUid.trim().isEmpty || requestedUid.trim() != user.uid) {
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'permission-denied',
        message: 'You can only access your own fitness assessments.',
      );
    }
    return user.uid;
  }

  CollectionReference<Map<String, dynamic>> _nestedCollection(String uid) {
    return _db
        .collection(_athletesCollection)
        .doc(uid)
        .collection(_fitnessCollection);
  }

  String _slug(String value) {
    return value
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
  }

  String documentIdFor(String category, {String? exerciseId}) {
    final base = _slug(category);
    if (exerciseId != null && exerciseId.trim().isNotEmpty) {
      final ex = _slug(exerciseId);
      if (ex.isNotEmpty) return '${base}_$ex';
    }
    return base;
  }

  /// Saves the latest assessment result AND appends an immutable history entry
  /// under `athletes/{uid}/fitness_assessments/{docId}/history/{attemptId}`.
  Future<FitnessAssessmentRecord> saveAssessment(
    FitnessAssessmentRecord record,
  ) async {
    final uid = _requireUid(record.uid);
    await _auth.getIdToken(forceRefresh: false);

    final id = record.id.isNotEmpty
        ? record.id
        : documentIdFor(record.category, exerciseId: record.exerciseId);
    if (id.isEmpty) {
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'invalid-argument',
        message: 'A fitness assessment category is required.',
      );
    }

    final payload = <String, dynamic>{
      'uid': uid,
      'category': record.category,
      'test_name': record.testName,
      'result_value': record.resultValue,
      'unit': record.unit,
      'notes': record.notes,
      if (record.exerciseId != null && record.exerciseId!.trim().isNotEmpty)
        'exercise_id': record.exerciseId!.trim(),
      if (record.calibrationUsed != null)
        'calibration_used': record.calibrationUsed,
      if (record.secondaryMetrics != null)
        'secondary_metrics': record.secondaryMetrics,
      if (record.feedback != null) 'feedback': record.feedback,
      if (record.assessmentSource != null &&
          record.assessmentSource!.trim().isNotEmpty)
        'assessment_source': record.assessmentSource!.trim(),
      'status': 'completed',
      'is_draft': false,
      'assessed_at': FieldValue.serverTimestamp(),
      'updated_at': FieldValue.serverTimestamp(),
    };

    final docRef = _nestedCollection(uid).doc(id);
    final historyRef = docRef.collection(_historySubcollection).doc();

    final batch = _db.batch();
    batch.set(docRef, payload, SetOptions(merge: true));
    batch.set(historyRef, payload);
    await batch.commit();

    final saved = await docRef.get();
    if (!saved.exists || saved.data() == null) {
      throw FirebaseException(
        plugin: 'cloud_firestore',
        code: 'data-loss',
        message: 'The fitness assessment could not be verified after saving.',
      );
    }

    return FitnessAssessmentRecord.fromJson({'id': saved.id, ...saved.data()!});
  }

  Future<List<FitnessAssessmentRecord>> getAssessments(String uid) async {
    final currentUid = _requireUid(uid);
    await _auth.getIdToken(forceRefresh: false);

    final nested = await _nestedCollection(currentUid).get();
    final records = nested.docs
        .map(
          (doc) =>
              FitnessAssessmentRecord.fromJson({'id': doc.id, ...doc.data()}),
        )
        .toList();

    if (records.isNotEmpty) return records;

    // Backward-compatible read-only lookup for legacy root assessments.
    try {
      final legacy = await _db
          .collection('fitness_assessments')
          .where('uid', isEqualTo: currentUid)
          .get();
      return legacy.docs
          .map(
            (doc) =>
                FitnessAssessmentRecord.fromJson({'id': doc.id, ...doc.data()}),
          )
          .toList();
    } catch (error) {
      debugPrint('Legacy fitness_assessments read skipped: $error');
      return const [];
    }
  }

  Future<List<FitnessAssessmentRecord>> getAssessmentHistory(
    String uid, {
    required String docId,
  }) async {
    final currentUid = _requireUid(uid);
    await _auth.getIdToken(forceRefresh: false);

    final snap = await _nestedCollection(currentUid)
        .doc(docId)
        .collection(_historySubcollection)
        .orderBy('assessed_at', descending: true)
        .limit(50)
        .get();

    return snap.docs
        .map(
          (doc) =>
              FitnessAssessmentRecord.fromJson({'id': doc.id, ...doc.data()}),
        )
        .toList();
  }

  // --- FastAPI AI / Computer Vision endpoints ---

  void setBackendBaseUrl(String? url) => ApiService.setRuntimeBaseUrl(url);

  Future<bool> checkBackendHealth({String? candidateUrl}) =>
      _api.checkHealth(candidateUrl: candidateUrl);

  Future<String?> discoverBackend() => _api.discoverReachableBaseUrl();

  static const MethodChannel _poseChannel = MethodChannel(
    'com.athletiq.athletiq/pose_landmarker',
  );

  bool get supportsOnDevicePose =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> warmupOnDevicePose() async {
    if (!supportsOnDevicePose) return false;
    try {
      final res = await _poseChannel.invokeMethod<dynamic>('warmup');
      return res is Map && res['ready'] == true;
    } catch (error) {
      debugPrint('On-device MediaPipe warmup failed: $error');
      return false;
    }
  }

  Future<void> closeOnDevicePose() async {
    if (!supportsOnDevicePose) return;
    try {
      await _poseChannel.invokeMethod<dynamic>('close');
    } catch (_) {}
  }

  /// Runs Google's official MediaPipe BlazePose (`pose_landmarker_lite.task`)
  /// natively on Android for an upright YUV420 camera stream frame.
  Future<Map<String, dynamic>?> detectPoseAndroidFrame({
    required Uint8List y,
    required Uint8List u,
    required Uint8List v,
    required int width,
    required int height,
    required int yRowStride,
    required int uvRowStride,
    required int uvPixelStride,
    required int rotationDegrees,
  }) async {
    if (!supportsOnDevicePose) return null;
    final raw = await _poseChannel.invokeMethod<dynamic>('detectFrame', {
      'y': y,
      'u': u,
      'v': v,
      'width': width,
      'height': height,
      'yRowStride': yRowStride,
      'uvRowStride': uvRowStride,
      'uvPixelStride': uvPixelStride,
      'rotationDegrees': rotationDegrees,
    });
    if (raw is! Map) return null;
    return Map<String, dynamic>.from(raw);
  }

  /// Runs on-device MediaPipe BlazePose on a captured JPEG frame.
  Future<Map<String, dynamic>?> detectPoseAndroidJpeg(Uint8List bytes) async {
    if (!supportsOnDevicePose) return null;
    final raw = await _poseChannel.invokeMethod<dynamic>('detectJpeg', {
      'bytes': bytes,
    });
    if (raw is! Map) return null;
    return Map<String, dynamic>.from(raw);
  }

  Future<Map<String, dynamic>> verifyFrame({
    required String testId,
    String? exerciseId,
    String? imageBase64,
    Map<String, Map<String, double>>? landmarks,
    String? detector,
    Map<String, dynamic>? frameQuality,
    bool returnLandmarks = true,
    Duration requestTimeout = const Duration(seconds: 15),
  }) async {
    final response = await _api.postJson(
      '/api/fitness-assessment/verify-frame',
      requestTimeout: requestTimeout,
      body: {
        'test_id': testId,
        'exercise_id': ?exerciseId,
        'image_base64': ?imageBase64,
        'landmarks': ?landmarks,
        'detector': ?detector,
        'frame_quality': ?frameQuality,
        'return_landmarks': returnLandmarks,
      },
    );
    if (response['success'] != true || response['data'] is! Map) {
      final message = response['message'];
      throw ApiException(
        message: message is String && message.trim().isNotEmpty
            ? message
            : 'The positioning endpoint returned an invalid response.',
        kind: ApiFailureKind.invalidResponse,
      );
    }

    final data = Map<String, dynamic>.from(response['data'] as Map);
    if (data['detector'] is! String || data['positioning_passed'] is! bool) {
      throw const ApiException(
        message:
            'The positioning endpoint response is missing detector or positioning status.',
        kind: ApiFailureKind.invalidResponse,
      );
    }
    return data;
  }

  Future<Map<String, dynamic>> calculate1RMRemote({
    required String exerciseId,
    required double weightKg,
    required int reps,
  }) async {
    final response = await _api.postJson(
      '/api/fitness-assessment/calculate-1rm',
      body: {'exercise_id': exerciseId, 'weight_kg': weightKg, 'reps': reps},
    );
    return Map<String, dynamic>.from(
      (response['data'] as Map?) ?? const <String, dynamic>{},
    );
  }

  Future<Map<String, dynamic>> analyzePoseSequenceRemote({
    required String testId,
    required List<Map<String, dynamic>> observations,
    String detector = 'mediapipe_android_blazepose',
  }) async {
    final response = await _api.postJson(
      '/api/fitness-assessment/analyze-pose-sequence',
      requestTimeout: const Duration(seconds: 30),
      body: {
        'test_id': testId,
        'detector': detector,
        'observations': observations,
      },
    );
    final data = response['data'];
    if (response['success'] != true || data is! Map) {
      throw const ApiException(
        message: 'The backend did not return a valid pose sequence result.',
      );
    }
    return Map<String, dynamic>.from(data);
  }

  Future<Map<String, dynamic>> analyzeSessionRemote(
    Map<String, dynamic> body,
  ) async {
    final response = await _api.postJson(
      '/api/fitness-assessment/analyze-session',
      body: body,
    );
    return Map<String, dynamic>.from(
      (response['data'] as Map?) ?? const <String, dynamic>{},
    );
  }

  Future<Map<String, dynamic>> _postAssessmentVideo(
    String path, {
    required List<int> videoBytes,
    required String fileName,
    required String contentType,
  }) async {
    final response = await _api.postMultipart(
      path,
      fields: const {},
      fileBytes: videoBytes,
      fileField: 'video',
      fileName: fileName,
      contentType: contentType,
      requestTimeout: const Duration(minutes: 2),
    );
    final data = response['data'];
    if (response['success'] != true || data is! Map) {
      throw const ApiException(
        message: 'The backend did not return a valid video analysis result.',
      );
    }
    return Map<String, dynamic>.from(data);
  }

  Future<Map<String, dynamic>> analyzeVerticalJumpVideo({
    required List<int> videoBytes,
    required String fileName,
    required String contentType,
  }) => _postAssessmentVideo(
    '/api/fitness-assessment/analyze-video/vertical-jump',
    videoBytes: videoBytes,
    fileName: fileName,
    contentType: contentType,
  );

  Future<Map<String, dynamic>> analyzeRulerDropVideo({
    required List<int> videoBytes,
    required String fileName,
    required String contentType,
  }) => _postAssessmentVideo(
    '/api/fitness-assessment/analyze-video/ruler-drop',
    videoBytes: videoBytes,
    fileName: fileName,
    contentType: contentType,
  );

  Future<Map<String, dynamic>> analyzeYBalanceVideo({
    required List<int> videoBytes,
    required String fileName,
    required String contentType,
  }) => _postAssessmentVideo(
    '/api/fitness-assessment/analyze-video/y-balance',
    videoBytes: videoBytes,
    fileName: fileName,
    contentType: contentType,
  );

  /// Pure local Epley calculation matching the backend formula so offline
  /// calculation remains accurate if the FastAPI server is unreachable.
  static double calculateEpley1RMLocal(double weightKg, int reps) {
    if (reps <= 1) return double.parse(weightKg.toStringAsFixed(2));
    return double.parse((weightKg * (1.0 + (reps / 30.0))).toStringAsFixed(2));
  }
}
