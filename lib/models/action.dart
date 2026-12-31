/// Core value types for Mm Freefall.
///
/// Everything in this file is original to this project. An [AgentAction] is
/// one small, inspectable step (scroll, click, type, ...). Plans are plain
/// lists of actions so the user can always see exactly what would happen
/// before anything is executed.
library;

/// How much freedom the agent has for a run.
enum AgentMode {
  /// Plan only. Nothing is executed; steps are shown in the log.
  dryRun,

  /// Plan only, with a companion preview showing where it would act.
  guide,

  /// Execute while the user uses other apps (consent required first).
  background,

  /// Execute with this app in front, step by step (consent required first).
  drive;

  bool get executes => this == AgentMode.background || this == AgentMode.drive;
  bool get needsConsent => executes;

  String get label => switch (this) {
    AgentMode.dryRun => 'Dry-run',
    AgentMode.guide => 'Guide',
    AgentMode.background => 'Background',
    AgentMode.drive => 'Drive',
  };
}

/// The kind of a single step.
enum ActionKind {
  scrollDown,
  scrollUp,
  nextTab,
  zoomIn,
  zoomOut,
  pressKeys,
  click,
  typeText,
  openApp,
  goBack,
  goHome,
  recents,
  swipe,
  find,
  wait,
  send,
  delete,
  pay,
  submit,
  screenshot,
  note,
}

/// One planned step.
class AgentAction {
  const AgentAction({
    required this.kind,
    required this.label,
    this.text,
    this.keys,
    this.app,
    this.x,
    this.y,
    this.x2,
    this.y2,
    this.amount = 1.0,
  });

  final ActionKind kind;

  /// Human-readable description shown in the log and companion preview.
  final String label;

  /// Text to type, or the target description for a click/find.
  final String? text;

  /// Key combination for [ActionKind.pressKeys], e.g. `ctrl+l` or `enter`.
  final String? keys;

  /// App name or package for [ActionKind.openApp].
  final String? app;

  /// Optional screen coordinates for a click / drag start.
  final double? x;
  final double? y;

  /// Optional drag end coordinates (v0.6.0, ActionKind.swipe from a
  /// planner "drag from x, y to x2, y2" line). Null for a plain
  /// swipe, whose end the executor derives from [amount].
  final double? x2;
  final double? y2;

  /// True when this step carries planner coordinates that may need
  /// frame -> display rescaling (see coordinate_scaler.dart).
  bool get hasCoordinates =>
      (kind == ActionKind.click || kind == ActionKind.swipe) &&
      x != null &&
      y != null;

  /// Relative size for scroll/zoom repeats (1.0 = normal step).
  final double amount;

  AgentAction copyWith({
    double? amount,
    String? label,
    double? x,
    double? y,
    double? x2,
    double? y2,
  }) => AgentAction(
    kind: kind,
    label: label ?? this.label,
    text: text,
    keys: keys,
    app: app,
    x: x ?? this.x,
    y: y ?? this.y,
    x2: x2 ?? this.x2,
    y2: y2 ?? this.y2,
    amount: amount ?? this.amount,
  );

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'label': label,
    if (text != null) 'text': text,
    if (keys != null) 'keys': keys,
    if (app != null) 'app': app,
    if (x != null) 'x': x,
    if (y != null) 'y': y,
    if (x2 != null) 'x2': x2,
    if (y2 != null) 'y2': y2,
    'amount': amount,
  };

  @override
  bool operator ==(Object other) =>
      other is AgentAction &&
      other.kind == kind &&
      other.label == label &&
      other.text == text &&
      other.keys == keys &&
      other.app == app &&
      other.x == x &&
      other.y == y &&
      other.x2 == x2 &&
      other.y2 == y2 &&
      other.amount == amount;

  @override
  int get hashCode =>
      Object.hash(kind, label, text, keys, app, x, y, x2, y2, amount);

  @override
  String toString() => 'AgentAction(${kind.name}, "$label")';
}

/// What happened to one step in the log.
enum StepStatus { planned, confirmed, executed, refused, failed, skipped }

/// One line of the step log.
class StepLogEntry {
  StepLogEntry({
    required this.action,
    required this.status,
    required this.detail,
    DateTime? at,
  }) : at = at ?? DateTime.now();

  final AgentAction action;
  final StepStatus status;
  final String detail;
  final DateTime at;

  String get timeLabel {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(at.hour)}:${two(at.minute)}:${two(at.second)}';
  }
}

/// Which planner turns a request into steps.
enum ProviderKind {
  demo,
  openAiCompatible,
  ollama;

  String get label => switch (this) {
    ProviderKind.demo => 'Demo (offline)',
    ProviderKind.openAiCompatible => 'OpenAI-compatible',
    ProviderKind.ollama => 'Ollama (local)',
  };
}

/// Provider configuration. Since v0.2.0 the settings (including the API
/// key) are saved in OS secure storage via SettingsStore; the key is
/// never logged and never written anywhere else.
class ProviderSettings {
  const ProviderSettings({
    this.kind = ProviderKind.demo,
    this.baseUrl = 'https://api.openai.com/v1',
    this.model = 'gpt-4o-mini',
    this.apiKey = '',
  });

  final ProviderKind kind;
  final String baseUrl;
  final String model;
  final String apiKey;

  ProviderSettings copyWith({
    ProviderKind? kind,
    String? baseUrl,
    String? model,
    String? apiKey,
  }) => ProviderSettings(
    kind: kind ?? this.kind,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    apiKey: apiKey ?? this.apiKey,
  );

  /// Sensible starting point when the user switches provider kind.
  static ProviderSettings defaultsFor(ProviderKind kind) => switch (kind) {
    ProviderKind.demo => const ProviderSettings(),
    ProviderKind.openAiCompatible => const ProviderSettings(
      kind: ProviderKind.openAiCompatible,
    ),
    ProviderKind.ollama => const ProviderSettings(
      kind: ProviderKind.ollama,
      baseUrl: 'http://127.0.0.1:11434/v1',
      model: 'llama3.1',
    ),
  };
}
