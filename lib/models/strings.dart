/// Simple in-code English / Burmese strings. The first-open default
/// follows the device locale (Burmese device -> Burmese UI, v0.9.1);
/// the toggle in the app bar switches the main labels either way.
library;

class AppStrings {
  const AppStrings({required this.burmese});

  final bool burmese;

  String pick(String en, String mm) => burmese ? mm : en;

  String get appName => 'Mm Freefall';
  String get tagline => pick(
    'Talk or type. It plans the steps, shows them, and only acts with your consent.',
    'ပြောပါ သို့မဟုတ် ရိုက်ပါ။ အဆင့်တွေကို ပြပြီးမှ သင့်ခွင့်ပြုချက်နဲ့သာ လုပ်ပါတယ်။',
  );
  String get askHint => pick(
    'What should it do? e.g. "scroll down" or "open Chrome and search for weather"',
    'ဘာလုပ်ရမလဲ? ဥပမာ "အောက်ဆင်း" သို့မဟုတ် "open Chrome and search for weather"',
  );
  String get talk => pick('Talk', 'ပြောမယ်');
  String get talkSub => pick('Push to talk', 'နှိပ်ပြီး ပြောပါ');
  String get run => pick('Run', 'လုပ်ပါ');
  String get stop => pick('Stop', 'ရပ်ပါ');
  String get mode => pick('Mode', 'ပုံစံ');
  String get settings => pick('Provider settings', 'Provider ဆက်တင်');
  String get stepLog => pick('Step log', 'အဆင့် မှတ်တမ်း');
  String get clearLog => pick('Clear log', 'မှတ်တမ်း ရှင်းပါ');
  String get companion => pick('Companion preview', 'အဖော် အကြိုမြင်ကွင်း');
  String get provider => pick('Provider', 'Provider');
  String get seeItWork =>
      pick('See it work (dry-run demo)', 'အလုပ်လုပ်ပုံ ကြည့်ပါ (dry-run)');
  // First-open (v0.9.1): Demo is preselected, no API key needed.
  String get demoPreselectedNoApi => pick(
    'Demo (offline) is already selected — no API key and no '
        'internet needed. Tap the button below, type, talk, or start '
        'a Demo live session right away. Add a provider later in '
        'Provider settings only if you want a real model.',
    'Demo (offline) ကို ရွေးထားပြီးပါပြီ — API key မလို၊ '
        'အင်တာနက် မလိုပါ။ အောက်က ခလုတ် နှိပ်ပါ၊ '
        'ရိုက်ပါ၊ ပြောပါ၊ သို့မဟုတ် Demo live session ကို '
        'ချက်ချင်း စပါ။ Model အစစ် လိုချင်မှသာ နောက်မှ Provider '
        'ဆက်တင်မှာ provider ထည့်ပါ။',
  );
  String get examples => pick('Try an instant command', 'အမြန် အမိန့် စမ်းပါ');

  // Voice (v0.2.0): locale follows this UI toggle — MM UI listens my-MM.
  String get talkHint => pick(
    'Hold Talk to speak, or tap to start/stop. English UI listens in '
        'English; switch to မြန်မာ to speak Burmese. Your words fill the '
        'box — check them, then tap Run. Nothing runs by itself.',
    'Talk ကို ဖိပြီး ပြောပါ၊ သို့မဟုတ် နှိပ်ပြီး စပါ/ရပ်ပါ။ မြန်မာ UI က '
        'မြန်မာလို နားထောင်ပါတယ်။ ပြောတာက စာကွက်ထဲ ဝင်ပါမယ် — စစ်ပြီး '
        'Run နှိပ်ပါ။ အလိုအလျောက် မလုပ်ပါ။',
  );
  String get listening => pick(
    'Listening… tap Talk or Cancel to stop.',
    'နားထောင်နေပါတယ်… ရပ်ဖို့ Talk သို့မဟုတ် Cancel နှိပ်ပါ။',
  );
  String get cancel => pick('Cancel', 'မလုပ်တော့ပါ');
  String get voiceFilled => pick(
    'Heard you. Check the text, then tap Run.',
    'ကြားရပါတယ်။ စာကို စစ်ပြီး Run နှိပ်ပါ။',
  );

  // Screen attach (v0.2.0): one-shot, opt-in, preview before send.
  String get attachScreen => pick('Attach screen', 'မျက်နှာပြင် တွဲပါ');
  String get removeScreen => pick('Remove screen', 'မျက်နှာပြင် ဖြုတ်ပါ');
  String get sendScreenToggle =>
      pick('Send screen to model', 'မျက်နှာပြင်ကို model ဆီ ပို့ပါ');
  String get screenAttachedWillSend => pick(
    'Screen attached. It will be sent to the provider when you tap Run.',
    'မျက်နှာပြင် တွဲထားပါတယ်။ Run နှိပ်ရင် provider ဆီ ပို့ပါမယ်။',
  );
  String get screenAttachedNotSent => pick(
    'Screen attached for preview only. It will NOT be sent — '
        '"Send screen to model" is off in Provider settings.',
    'မျက်နှာပြင်က အကြိုမြင်ဖို့ပဲ တွဲထားပါတယ်။ မပို့ပါ — '
        'Provider ဆက်တင်မှာ "မျက်နှာပြင်ကို model ဆီ ပို့ပါ" ပိတ်ထားပါတယ်။',
  );
  String get screenAttachedDemoNotSent => pick(
    'Screen attached for preview only. Demo is offline, so it '
        'will NOT be sent anywhere.',
    'မျက်နှာပြင်က အကြိုမြင်ဖို့ပဲ တွဲထားပါတယ်။ Demo က offline '
        'မို့ ဘယ်ကိုမှ မပို့ပါ။',
  );

  String get clearSavedKey =>
      pick('Clear saved key', 'သိမ်းထားတဲ့ key ရှင်းပါ');
  String get focusAskHint => pick(
    'Ctrl+Space: jump to the ask box · Esc: pause · Esc twice quickly: stop',
    'Ctrl+Space: မေးတဲ့ကွက်ဆီ သွားပါ · Esc: ခဏရပ်ပါ · Esc နှစ်ခါ မြန်မြန်: ရပ်ပါ',
  );

  // Per-app notes + decider (v0.3.0).
  String get appNotes => pick('Per-app notes', 'App အလိုက် မှတ်စု');
  String get appNotesHint => pick(
    'Notes you write about an app (e.g. Chrome: "search box is at the '
        'top"). A matching note is sent to the provider as untrusted '
        'guidance. Notes never disable safety confirmations — send, '
        'delete, pay and submit still ask first, and passwords are '
        'still refused. Demo and instant commands ignore notes.',
    'App တစ်ခုအကြောင်း သင်ရေးတဲ့ မှတ်စု (ဥပမာ Chrome: "ရှာတဲ့ကွက် '
        'အပေါ်မှာ")။ ကိုက်ညီတဲ့ မှတ်စုကို provider ဆီ မယုံကြည်ရတဲ့ '
        'လမ်းညွှန်အဖြစ် ပို့ပါတယ်။ မှတ်စုက လုံခြုံရေး အတည်ပြုချက်ကို '
        'ဘယ်တော့မှ မပိတ်ပါ — send, delete, pay, submit က အရင် '
        'မေးဆဲပါ၊ စကားဝှက်ကို ငြင်းဆဲပါ။ Demo နဲ့ အမြန်အမိန့်တွေက '
        'မှတ်စုကို လျစ်လျူရှုပါတယ်။',
  );
  String get addNote => pick('Add note', 'မှတ်စု ထည့်ပါ');
  String get editNote => pick('Edit note', 'မှတ်စု ပြင်ပါ');
  String get deleteNote => pick('Delete note', 'မှတ်စု ဖျက်ပါ');
  String get noteAppLabel => pick('App name', 'App နာမည်');
  String get noteTextLabel => pick('Note', 'မှတ်စု');
  String get noNotes =>
      pick('No per-app notes yet.', 'App အလိုက် မှတ်စု မရှိသေးပါ။');
  String get askModelDecide =>
      pick('Ask model to decide', 'Model ကို ဆုံးဖြတ်ခိုင်းပါ');
  String get askModelDecideHint => pick(
    'Off by default. When on (and a provider is chosen), before each '
        'Background/Drive step the model is asked for a structured '
        'verdict — proceed, risky, stale or already done. Invalid or '
        'slow replies fall back to the offline heuristic. A verdict '
        'never overrides the safety gate.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် (provider ရွေးထားရင်) '
        'Background/Drive အဆင့်တိုင်း မလုပ်ခင် model ကို ဆုံးဖြတ်ချက် '
        'တောင်းပါတယ် — ဆက်လုပ်၊ အန္တရာယ်ရှိ၊ ဟောင်းနေပြီ၊ '
        'ပြီးပြီ။ အဖြေ မမှန်ရင် သို့မဟုတ် နှေးရင် offline heuristic '
        'က ဆုံးဖြတ်ပါတယ်။ ဆုံးဖြတ်ချက်က လုံခြုံရေး စစ်ဆေးမှုကို '
        'ဘယ်တော့မှ မကျော်ပါ။',
  );

  // Live session (v0.3.0): turn-based, not realtime streaming.
  String get liveSession => pick('Live session', 'Live session');
  String get liveStart => pick('Start live session', 'Live session စပါ');
  String get liveStop => pick('Stop live session', 'Live session ရပ်ပါ');
  String get liveHonestLabel => pick(
    'Turn-based live session — not a realtime streaming API. Each '
        'turn: listen or type, plan, act by the mode rules, log the '
        'result, then listen again.',
    'အလှည့်ကျ live session — realtime streaming API မဟုတ်ပါ။ '
        'အလှည့်တိုင်း: နားထောင် သို့မဟုတ် ရိုက်၊ အစီအစဉ်ချ၊ '
        'ပုံစံ စည်းမျဉ်းအတိုင်း လုပ်၊ ရလဒ် မှတ်၊ ပြီးရင် '
        'ပြန်နားထောင်ပါတယ်။',
  );
  // Demo live (v0.9.1): fully offline scripted planner + instant
  // commands, typed or voice turns, screen attach preview-only.
  String get liveDemoOffline => pick(
    'Demo live session (offline): no API key, no internet, '
        'nothing leaves this device. Each turn uses instant '
        'commands first, then the scripted Demo planner. Type a '
        'turn, or talk when voice works. An attached screen is '
        'preview only and is never sent.',
    'Demo live session (offline): API key မလို၊ အင်တာနက် မလို၊ '
        'ဒီစက်က ဘာမှ မထွက်ပါ။ အလှည့်တိုင်း အမြန်အမိန့်တွေကို '
        'အရင် သုံးပြီး၊ ပြီးရင် Demo planner က အစီအစဉ်ချပါတယ်။ '
        'ရိုက်ပါ၊ သို့မဟုတ် အသံ ရရင် ပြောပါ။ တွဲထားတဲ့ '
        'မျက်နှာပြင်က အကြိုမြင်ဖို့ပဲ၊ ဘယ်တော့မှ မပို့ပါ။',
  );
  String get liveListening => pick(
    'Live: listening… speak your turn.',
    'Live: နားထောင်နေပါတယ်… ပြောပါ။',
  );
  String get liveTypeTurn => pick(
    'Live: type your turn, then tap Send turn.',
    'Live: ရိုက်ပြီး Send turn နှိပ်ပါ။',
  );
  String get liveSendTurn => pick('Send turn', 'အလှည့် ပို့ပါ');
  String get liveLog => pick('Live session log', 'Live session မှတ်တမ်း');

  // Pause / stop (v0.3.0).
  String get pausedTitle => pick('Paused', 'ခဏရပ်ထားပါတယ်');
  String get pausedByInput => pick(
    'Your touch or key press paused the run. Resume when ready, or stop.',
    'သင့်ထိတွေ့မှု သို့မဟုတ် ခလုတ်နှိပ်မှုက အလုပ်ကို ခဏရပ်ထားပါတယ်။ '
        'အဆင်သင့်ဖြစ်ရင် ဆက်လုပ်ပါ၊ သို့မဟုတ် ရပ်ပါ။',
  );
  String get pausedByEsc => pick(
    'Esc paused the run. Press Esc again quickly to stop fully, or resume.',
    'Esc က အလုပ်ကို ခဏရပ်ထားပါတယ်။ လုံးဝရပ်ဖို့ Esc ကို '
        'မြန်မြန် ထပ်နှိပ်ပါ၊ သို့မဟုတ် ဆက်လုပ်ပါ။',
  );
  String get resume => pick('Resume', 'ဆက်လုပ်ပါ');

  // Bench / replay (v0.3.0).
  String get benchTitle => pick('Last run bench', 'နောက်ဆုံး run bench');
  String get benchCopy => pick('Copy bench', 'Bench ကူးပါ');
  String get benchCopied => pick(
    'Bench copied to clipboard.',
    'Bench ကို clipboard ဆီ ကူးပြီးပါပြီ။',
  );
  String get replay =>
      pick('Replay last request', 'နောက်ဆုံး တောင်းဆိုချက် ပြန်လုပ်ပါ');

  // Packs (v0.4.0).
  String get packs => pick('Packs', 'Pack များ');
  String get bundledPacks => pick('Bundled packs', 'ပါဝင်ပြီးသား pack များ');
  String get bundledPacksHint => pick(
    'Readable Zepa rule packs bundled with the app (in the zepa/ '
        'folder). They mirror the rules that run; listing them here '
        'does not change behaviour.',
    'App နဲ့အတူ ပါတဲ့ ဖတ်လို့ရတဲ့ Zepa စည်းမျဉ်း pack များ '
        '(zepa/ folder ထဲမှာ)။ အလုပ်လုပ်နေတဲ့ စည်းမျဉ်းတွေနဲ့ '
        'တူညီပါတယ်။ ဒီမှာ ပြတာက အပြုအမူကို မပြောင်းပါ။',
  );
  String get customPack => pick('Custom instant pack', 'ကိုယ်ပိုင် အမြန် pack');
  String get customPackHint => pick(
    'Paste your own instant phrases, one per line: '
        '"phrase => action", for example "open gmail => open_app Gmail". '
        '# starts a comment. Phrases can be English or Burmese and '
        'match before the planner. Risky actions (send, delete, pay, '
        'submit, screenshot, pressing Enter) and anything mentioning '
        'a password are rejected. Up to 100 entries. Saved in secure '
        'storage when you tap Save below.',
    'ကိုယ်ပိုင် အမြန်စကားစုတွေကို တစ်ကြောင်းတစ်ခု ကူးထည့်ပါ: '
        '"phrase => action"၊ ဥပမာ "open gmail => open_app Gmail"။ '
        '# က မှတ်ချက်ပါ။ စကားစုက အင်္ဂလိပ် သို့မဟုတ် မြန်မာ '
        'ဖြစ်နိုင်ပြီး planner မတိုင်ခင် ကိုက်ညီပါတယ်။ အန္တရာယ်ရှိတဲ့ '
        'action (send, delete, pay, submit, screenshot, Enter နှိပ်တာ) '
        'နဲ့ စကားဝှက် ပါတာကို ငြင်းပါတယ်။ အများဆုံး ၁၀၀ ခု။ '
        'အောက်က Save နှိပ်ရင် လုံခြုံသိမ်းဆည်းမှုမှာ သိမ်းပါတယ်။',
  );
  String get importPack => pick('Import pack', 'Pack ထည့်ပါ');
  String get deletePack =>
      pick('Delete imported pack', 'ထည့်ထားတဲ့ pack ဖျက်ပါ');
  String get noCustomPack =>
      pick('No custom pack imported yet.', 'ကိုယ်ပိုင် pack မထည့်ရသေးပါ။');
  String customPackCount(int count) => pick(
    'Custom instant pack: $count phrase${count == 1 ? '' : 's'} imported.',
    'ကိုယ်ပိုင် အမြန် pack: စကားစု $count ခု ထည့်ထားပါတယ်။',
  );

  // Speak results (v0.5.0): off by default, final summary only.
  String get speakResults => pick('Speak results', 'ရလဒ် ဖတ်ပြပါ');
  String get speakResultsHint => pick(
    'Off by default. When on, the final summary of a run or live '
        'turn (e.g. "Done. 3 executed, 0 skipped, 0 failed.") is '
        'spoken aloud in the UI language — English UI speaks '
        'English, မြန်မာ UI speaks Burmese. Steps are never spoken '
        'one by one. Esc or Stop stops the speech. Android uses the '
        'system speech engine, macOS the system voice, Linux '
        'espeak-ng or spd-say if installed; on Windows and iOS it '
        'is not available in this version and the log says so.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် run သို့မဟုတ် live '
        'အလှည့်ရဲ့ နောက်ဆုံး အကျဉ်းချုပ်ကို UI ဘာသာနဲ့ '
        'ဖတ်ပြပါတယ် — မြန်မာ UI က မြန်မာလို ဖတ်ပါတယ်။ '
        'အဆင့်တွေကို တစ်ခုချင်း မဖတ်ပါ။ Esc သို့မဟုတ် Stop က '
        'အသံကို ရပ်ပါတယ်။ Android က စနစ် အသံအင်ဂျင်၊ macOS က '
        'စနစ် အသံ၊ Linux က espeak-ng သို့မဟုတ် spd-say '
        'ရှိရင် သုံးပါတယ်။ Windows နဲ့ iOS မှာ ဒီဗားရှင်း '
        'မရဘဲ မှတ်တမ်းမှာ ပြောပါမယ်။',
  );

  // Android accessibility privacy (v0.5.0): named-target click and
  // typing need to look at visible labels; say exactly what happens.
  String get accessibilityPrivacyNote => pick(
    'Android accessibility (Drive/Background): to click a button '
        'you named (e.g. "click Search") and to type into the '
        'focused field, Mm Freefall reads the visible labels on '
        'screen on this device only, just to find that target. '
        'Screen content is never sent anywhere, stored, or read '
        'while you are not running a step. Typing into a password '
        'field is always refused.',
    'Android accessibility (Drive/Background): သင်ပြောတဲ့ '
        'ခလုတ်ကို နှိပ်ဖို့ (ဥပမာ "click Search") နဲ့ '
        'ရွေးထားတဲ့ကွက်ထဲ ရိုက်ဖို့ Mm Freefall က မျက်နှာပြင်ပေါ်က '
        'မြင်ရတဲ့ အညွှန်းတွေကို ဒီစက်ထဲမှာပဲ ဖတ်ပါတယ်၊ '
        'အဲဒီနေရာ ရှာဖို့ပဲပါ။ မျက်နှာပြင် အကြောင်းအရာကို '
        'ဘယ်ကိုမှ မပို့ပါ၊ မသိမ်းပါ၊ အဆင့် မလုပ်ချိန်မှာ '
        'မဖတ်ပါ။ စကားဝှက်ကွက်ထဲ ရိုက်တာကို အမြဲ ငြင်းပါတယ်။',
  );

  // Continuous screen in Live + private mode + exclusions (v0.6.0).
  String get continuousScreen =>
      pick('Continuous screen in Live', 'Live မှာ မျက်နှာပြင် ဆက်တိုက်ဖမ်းပါ');
  String get continuousScreenHint => pick(
    'Off by default. When on — and "Send screen to model" is also '
        'on — a screen frame is captured every few seconds during a '
        'live session only. Unchanged frames are skipped on this '
        'device; a changed frame is attached to your next live turn '
        'and is never sent by itself without a request. Capture '
        'pauses while private mode is on or the app is in the '
        'background, and stops when the live session ends. Kept / '
        'skipped frame counts are written to the log.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားပြီး "မျက်နှာပြင်ကို model ဆီ '
        'ပို့ပါ" လည်း ဖွင့်ထားရင် live session အတွင်းမှာပဲ '
        'စက္ကန့်အနည်းငယ်တိုင်း မျက်နှာပြင်ပုံ ဖမ်းပါတယ်။ '
        'မပြောင်းတဲ့ပုံတွေကို ဒီစက်မှာပဲ ကျော်ပါတယ်။ ပြောင်းတဲ့ပုံကို '
        'နောက် live အလှည့်နဲ့ တွဲပါတယ်၊ တောင်းဆိုချက်မရှိဘဲ '
        'သီးသန့် ဘယ်တော့မှ မပို့ပါ။ Private mode ဖွင့်ထားချိန် '
        'သို့မဟုတ် app နောက်ကွယ်ရောက်ချိန်မှာ ဖမ်းတာ ရပ်ထားပြီး '
        'live session ပြီးရင် ရပ်ပါတယ်။ ထားတဲ့ပုံ / ကျော်တဲ့ပုံ '
        'အရေအတွက်ကို မှတ်တမ်းမှာ ရေးပါတယ်။',
  );
  String get continuousInterval => pick('Capture every', 'ဖမ်းမယ့် အချိန်ခြား');
  String continuousIntervalLabel(int seconds) =>
      pick('${seconds}s', '$seconds စက္ကန့်');

  String get privateMode => pick('Private mode', 'Private mode');
  String get privateModeHint => pick(
    'Off by default. When on, no screen is attached, continuously '
        'captured, or sent to the planner — "Attach screen" and '
        'continuous capture are blocked. Instant commands and Demo '
        'still work, and your request text still goes to the '
        'provider you chose.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် မျက်နှာပြင်ကို မတွဲပါ၊ '
        'ဆက်တိုက် မဖမ်းပါ၊ planner ဆီ မပို့ပါ — "မျက်နှာပြင် '
        'တွဲပါ" နဲ့ ဆက်တိုက်ဖမ်းတာကို ပိတ်ထားပါတယ်။ '
        'အမြန်အမိန့်နဲ့ Demo က အလုပ်လုပ်ဆဲပါ၊ တောင်းဆိုစာသားက '
        'ရွေးထားတဲ့ provider ဆီ သွားဆဲပါ။',
  );
  String get privateModeBanner => pick(
    'Private mode is ON — no screen will be attached, captured '
        'continuously, or sent to the planner. Instant commands '
        'and Demo still work.',
    'Private mode ဖွင့်ထားပါတယ် — မျက်နှာပြင်ကို မတွဲပါ၊ '
        'ဆက်တိုက် မဖမ်းပါ၊ planner ဆီ မပို့ပါ။ အမြန်အမိန့်နဲ့ '
        'Demo က အလုပ်လုပ်ဆဲပါ။',
  );

  String get excludedApps => pick(
    'Never attach screen for these apps',
    'ဒီ app တွေအတွက် မျက်နှာပြင် မတွဲပါနဲ့',
  );
  String get excludedAppsHint => pick(
    'App names, e.g. your bank app. If a request mentions one of '
        'these apps, or the plan opens one, no screen image is '
        'attached to that turn — the log says so plainly. The app '
        'can still be opened; only the screen image is blocked. '
        'Saved in secure storage when you tap Save below.',
    'App နာမည်များ၊ ဥပမာ သင့်ဘဏ် app။ တောင်းဆိုချက်မှာ ဒီ app '
        'တစ်ခု ပါရင် သို့မဟုတ် အစီအစဉ်က တစ်ခုကို ဖွင့်ရင် အဲဒီ '
        'အလှည့်မှာ မျက်နှာပြင်ပုံ မတွဲပါ — မှတ်တမ်းမှာ '
        'ရှင်းရှင်းလင်းလင်း ပြောပါမယ်။ App ကို ဖွင့်လို့ ရဆဲပါ၊ '
        'မျက်နှာပြင်ပုံပဲ ပိတ်တာပါ။ အောက်က Save နှိပ်ရင် '
        'လုံခြုံသိမ်းဆည်းမှုမှာ သိမ်းပါတယ်။',
  );
  String get excludedAppLabel => pick('App name', 'App နာမည်');
  String get addExcludedApp => pick('Add app', 'App ထည့်ပါ');
  String get noExcludedApps =>
      pick('No excluded apps yet.', 'ပိတ်ထားတဲ့ app မရှိသေးပါ။');
  String get deleteExcludedApp => pick('Remove app', 'App ဖြုတ်ပါ');

  // Windows voice via brain whisper + update check (v0.7.0).
  String get transcribing => pick(
    'Transcribing on this machine (local whisper)…',
    'ဒီစက်ထဲမှာပဲ စာသားပြောင်းနေပါတယ် (local whisper)…',
  );
  String get updates => pick('Updates', 'Update များ');
  String get checkForUpdates =>
      pick('Check for updates', 'Update ရှိမရှိ စစ်ပါ');
  String get checkingForUpdates => pick(
    'Checking GitHub for the latest release…',
    'GitHub မှာ နောက်ဆုံး release စစ်နေပါတယ်…',
  );
  String get autoCheckUpdates =>
      pick('Check for updates on start', 'စတင်ချိန်မှာ update စစ်ပါ');
  String get autoCheckUpdatesHint => pick(
    'Off by default. When on, the app asks GitHub once on start '
        'whether a newer Mm Freefall release exists. It never '
        'downloads or installs anything by itself — you get the '
        'release link to open or copy.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် app စတင်ချိန်မှာ GitHub ကို '
        'တစ်ခါ မေးပြီး release အသစ် ရှိမရှိ စစ်ပါတယ်။ အလိုအလျောက် '
        'download / install ဘယ်တော့မှ မလုပ်ပါ — release link ကို '
        'ဖွင့်ဖို့ သို့မဟုတ် ကူးဖို့ ပြပေးပါမယ်။',
  );
  String currentVersionLabel(String version) =>
      pick('This version: $version', 'ဒီဗားရှင်း: $version');
  String updateAvailableTitle(String version) =>
      pick('Update available: $version', 'Update အသစ် ရှိပါတယ်: $version');
  String get upToDateTitle =>
      pick('You are up to date', 'နောက်ဆုံးဗားရှင်း ဖြစ်ပါတယ်');
  String upToDateBody(String current, String latest) => pick(
    'This version ($current) is the latest release on GitHub '
        '($latest). Nothing was downloaded.',
    'ဒီဗားရှင်း ($current) က GitHub မှာ နောက်ဆုံး release '
        '($latest) ဖြစ်ပါတယ်။ ဘာမှ download မလုပ်ပါ။',
  );
  String updateAvailableBody(String current, String latest) => pick(
    'Mm Freefall $latest is available (you have $current). '
        'Nothing is downloaded or installed automatically — '
        'copy the release link below and get it yourself when '
        'you are ready.',
    'Mm Freefall $latest ရပါပြီ (သင့်မှာ $current ရှိပါတယ်)။ '
        'အလိုအလျောက် download / install မလုပ်ပါ — အောက်က '
        'release link ကို ကူးပြီး အဆင်သင့်ဖြစ်မှ ကိုယ်တိုင် ယူပါ။',
  );
  String get copyReleaseLink => pick('Copy link', 'Link ကူးပါ');
  String get releaseLinkCopied =>
      pick('Release link copied.', 'Release link ကူးပြီးပါပြီ။');
  String get updateCheckFailed =>
      pick('Update check failed', 'Update စစ်တာ မအောင်မြင်ပါ');

  // Run history (v0.8.0): opt-in, default OFF, last 20, redacted.
  String get runHistory => pick('Run history', 'Run မှတ်တမ်း');
  String get saveRunHistory => pick('Save run history', 'Run မှတ်တမ်း သိမ်းပါ');
  String get saveRunHistoryHint => pick(
    'Off by default. When on, the last 20 runs are kept on this '
        'device in secure storage: request, mode, result summary, '
        'time and step count only. No screen image and no API key '
        'are ever saved, and password-like values in the text are '
        'replaced with [redacted]. Turning this off stops saving '
        'new runs; history already saved stays until you clear it '
        'on the History screen.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် နောက်ဆုံး run ၂၀ ခုကို '
        'ဒီစက်ရဲ့ လုံခြုံသိမ်းဆည်းမှုမှာ သိမ်းပါတယ်: တောင်းဆိုချက်၊ '
        'ပုံစံ၊ ရလဒ် အကျဉ်းချုပ်၊ အချိန်နဲ့ အဆင့် အရေအတွက်ပဲ။ '
        'မျက်နှာပြင်ပုံနဲ့ API key ကို ဘယ်တော့မှ မသိမ်းပါ၊ '
        'စာသားထဲက စကားဝှက်နဲ့တူတာတွေကို [redacted] နဲ့ '
        'အစားထိုးပါတယ်။ ပိတ်လိုက်ရင် run အသစ် မသိမ်းတော့ပါ၊ '
        'သိမ်းပြီးသား မှတ်တမ်းက History မျက်နှာပြင်မှာ '
        'မရှင်းမချင်း ရှိနေပါမယ်။',
  );
  String get historyEmpty => pick(
    'No saved runs yet. Turn on "Save run history" in Provider '
        'settings, then run something — the last 20 runs will '
        'appear here.',
    'သိမ်းထားတဲ့ run မရှိသေးပါ။ Provider ဆက်တင်မှာ '
        '"Run မှတ်တမ်း သိမ်းပါ" ဖွင့်ပြီး တစ်ခုခု လုပ်ပါ — '
        'နောက်ဆုံး run ၂၀ ခု ဒီမှာ ပေါ်ပါမယ်။',
  );
  String get historySavingOff => pick(
    'Saving is currently OFF, so new runs are not being added. '
        'What is shown below was saved earlier.',
    'အခု သိမ်းတာ ပိတ်ထားလို့ run အသစ်တွေ မထည့်ပါ။ '
        'အောက်က ပြထားတာက အရင် သိမ်းထားတာပါ။',
  );
  String get historyPrivacyNote => pick(
    'Kept on this device only, in secure storage. No screen '
        'image, no API key. Password-like values are replaced '
        'with [redacted] before saving.',
    'ဒီစက်ထဲမှာပဲ လုံခြုံသိမ်းဆည်းမှုမှာ ထားပါတယ်။ '
        'မျက်နှာပြင်ပုံ မပါ၊ API key မပါ။ စကားဝှက်နဲ့တူတာတွေကို '
        'မသိမ်းခင် [redacted] နဲ့ အစားထိုးပါတယ်။',
  );
  String get exportHistory => pick('Copy history', 'မှတ်တမ်း ကူးပါ');
  String get historyCopied => pick(
    'History copied to clipboard.',
    'မှတ်တမ်းကို clipboard ဆီ ကူးပြီးပါပြီ။',
  );
  String get clearHistory => pick('Clear history', 'မှတ်တမ်း ရှင်းပါ');
  String get clearHistoryTitle =>
      pick('Clear run history?', 'Run မှတ်တမ်း ရှင်းမလား?');
  String get clearHistoryBody => pick(
    'All saved runs on this device will be removed. This cannot '
        'be undone. The "Save run history" setting itself does '
        'not change.',
    'ဒီစက်မှာ သိမ်းထားတဲ့ run အားလုံး ဖယ်ရှားပါမယ်။ '
        'ပြန်ယူလို့ မရပါ။ "Run မှတ်တမ်း သိမ်းပါ" ဆက်တင်က '
        'မပြောင်းပါ။',
  );
  String get historyCleared =>
      pick('Run history cleared.', 'Run မှတ်တမ်း ရှင်းပြီးပါပြီ။');
  String historySteps(int count) =>
      pick('$count step${count == 1 ? '' : 's'}', 'အဆင့် $count ခု');

  // Desktop brain status (v0.8.0).
  String get brainTitle => pick('Desktop brain', 'Desktop brain');
  String get brainChecking => pick(
    'Checking the local Go brain (127.0.0.1:8765)…',
    'Local Go brain (127.0.0.1:8765) စစ်နေပါတယ်…',
  );
  String brainOk(String? version) => pick(
    'Brain is running${version == null ? '' : ' (version $version)'} '
        'at 127.0.0.1:8765. Screen attach, Background/Drive and '
        'voice transcription can use it.',
    'Brain က 127.0.0.1:8765 မှာ run နေပါတယ်'
        '${version == null ? '' : ' (version $version)'}။ '
        'မျက်နှာပြင် တွဲတာ၊ Background/Drive နဲ့ အသံ '
        'စာသားပြောင်းတာက သုံးနိုင်ပါတယ်။',
  );
  String get brainNotRunning => pick(
    'Brain is not running — nothing answered at 127.0.0.1:8765. '
        'Screen attach, Background/Drive execution and '
        'Windows/Linux voice transcription need it. Dry-run, '
        'Guide, planning and instant commands still work.',
    'Brain မ run ပါ — 127.0.0.1:8765 မှာ ဘာမှ မဖြေပါ။ '
        'မျက်နှာပြင် တွဲတာ၊ Background/Drive လုပ်ဆောင်တာနဲ့ '
        'Windows/Linux အသံ စာသားပြောင်းတာက လိုပါတယ်။ '
        'Dry-run, Guide, အစီအစဉ်ချတာနဲ့ အမြန်အမိန့်တွေက '
        'အလုပ်လုပ်ဆဲပါ။',
  );
  String brainWrongResponse(String? detail) => pick(
    'Something answered at 127.0.0.1:8765, but it is not a '
        'healthy Mm Freefall brain${detail == null ? '' : ' ($detail)'}. '
        'Another program may be using that port, or the brain is '
        'an old/broken build. Close that program or update the '
        'brain, then check again. No second brain was started.',
    '127.0.0.1:8765 မှာ တစ်ခုခု ဖြေပါတယ်၊ ဒါပေမယ့် Mm '
        'Freefall brain အကောင်း မဟုတ်ပါ'
        '${detail == null ? '' : ' ($detail)'}။ တခြား program က '
        'အဲဒီ port သုံးနေတာ သို့မဟုတ် brain က ဟောင်း/ပျက်နေတာ '
        'ဖြစ်နိုင်ပါတယ်။ အဲဒီ program ကို ပိတ်ပါ သို့မဟုတ် brain '
        'ကို update လုပ်ပြီး ပြန်စစ်ပါ။ Brain နောက်တစ်ခု '
        'မစပါ။',
  );
  String get brainTimeout => pick(
    'Something at 127.0.0.1:8765 accepted the connection but did '
        'not answer in time. The brain may be stuck — restart it, '
        'then check again.',
    '127.0.0.1:8765 က ချိတ်ဆက်မှုကို လက်ခံပြီး အချိန်မီ '
        'မဖြေပါ။ Brain ရပ်နေနိုင်ပါတယ် — ပြန် စပြီး '
        'ပြန်စစ်ပါ။',
  );
  String get brainStartInstructions => pick(
    'To start it yourself: put the mm-freefall-brain program '
        'beside this app (or anywhere), open a terminal in that '
        'folder, run the command below, and leave that terminal '
        'open while you use the app. Then tap "Check again".',
    'ကိုယ်တိုင် စဖို့: mm-freefall-brain program ကို ဒီ app '
        'ဘေးမှာ (သို့မဟုတ် ကြိုက်တဲ့နေရာ) ထားပါ၊ အဲဒီ folder မှာ '
        'terminal ဖွင့်ပါ၊ အောက်က command ကို run ပါ၊ app '
        'သုံးနေချိန် terminal ကို ဖွင့်ထားပါ။ ပြီးရင် '
        '"ပြန်စစ်ပါ" နှိပ်ပါ။',
  );
  String get brainCopyCommand => pick('Copy command', 'Command ကူးပါ');
  String get brainCommandCopied =>
      pick('Start command copied.', 'စတဲ့ command ကူးပြီးပါပြီ။');
  String get brainCheckAgain => pick('Check again', 'ပြန်စစ်ပါ');
  String get brainStartNow => pick('Start brain', 'Brain စပါ');
  String get brainBundledFound => pick(
    'A brain program was found beside this app, so it can be '
        'started from here.',
    'ဒီ app ဘေးမှာ brain program တွေ့လို့ ဒီကနေ '
        'စနိုင်ပါတယ်။',
  );
  String get brainBundledMissing => pick(
    'No brain program was found beside this app, so the app '
        'cannot start it for you. Download mm-freefall-brain from '
        'the Mm Freefall release page and put it beside this app, '
        'or start it yourself with the command below.',
    'ဒီ app ဘေးမှာ brain program မတွေ့လို့ app က '
        'စပေးလို့ မရပါ။ Mm Freefall release စာမျက်နှာကနေ '
        'mm-freefall-brain ကို download လုပ်ပြီး ဒီ app ဘေးမှာ '
        'ထားပါ၊ သို့မဟုတ် အောက်က command နဲ့ ကိုယ်တိုင် စပါ။',
  );
  String brainLaunchFailed(String? detail) => pick(
    'The brain beside this app could not start'
        '${detail == null ? '' : ': $detail'}. '
        'Try the command below in a terminal to see the full error.',
    'ဒီ app ဘေးက brain က စလို့ မရပါ'
        '${detail == null ? '' : ': $detail'}။ အမှား အပြည့်အစုံ '
        'မြင်ဖို့ အောက်က command ကို terminal မှာ စမ်းပါ။',
  );
  // Zepa policy bridge line in the brain card (v0.9.0): status +
  // source from the brain's /health. Bundled is the desktop
  // default on Windows/Linux/macOS (pinned zepa 2.15.0, v1.3.0).
  String brainZepaBridge(String? status, String? source) {
    if (status == 'ready' && source == 'bundled') {
      return pick(
        'Zepa policy bridge: on (bundled beside the brain, '
            'escalate-only — it can only make a step stricter). '
            'Set MM_FREEFALL_ZEPA=off before starting the brain '
            'to disable it.',
        'Zepa policy bridge: ဖွင့်ထားပါတယ် (brain ဘေးမှာ ပါလာပြီး '
            'escalate-only — အဆင့်ကို ပိုတင်းကျပ်အောင်ပဲ လုပ်နိုင်ပါတယ်)။ '
            'ပိတ်ချင်ရင် brain မစခင် MM_FREEFALL_ZEPA=off ထားပါ။',
      );
    }
    if (status == 'ready') {
      return pick(
        'Zepa policy bridge: on (your MM_FREEFALL_ZEPA_BIN / '
            'MM_FREEFALL_ZEPA_PACK pair, escalate-only).',
        'Zepa policy bridge: ဖွင့်ထားပါတယ် (သင့် MM_FREEFALL_ZEPA_BIN / '
            'MM_FREEFALL_ZEPA_PACK အတွဲ၊ escalate-only)။',
      );
    }
    if (status == 'misconfigured') {
      return pick(
        'Zepa policy bridge: misconfigured — the built-in safety '
            'gate runs alone. Check MM_FREEFALL_ZEPA_BIN and '
            'MM_FREEFALL_ZEPA_PACK (both must point at real files), '
            'or unset both to use the bundled pair.',
        'Zepa policy bridge: ဆက်တင် မမှန်ပါ — built-in safety gate '
            'တစ်ခုတည်း run ပါတယ်။ MM_FREEFALL_ZEPA_BIN နဲ့ '
            'MM_FREEFALL_ZEPA_PACK စစ်ပါ (နှစ်ခုလုံး file အစစ် ဖြစ်ရပါမယ်) '
            'သို့မဟုတ် ပါလာတဲ့ အတွဲ သုံးဖို့ နှစ်ခုလုံး ဖြုတ်ပါ။',
      );
    }
    return pick(
      'Zepa policy bridge: off — the built-in safety gate runs '
          'alone. Windows/Linux/macOS packages bundle pinned zepa '
          '2.15.0 beside the brain (macOS: in app Resources). '
          'MM_FREEFALL_ZEPA=off also turns it off.',
      'Zepa policy bridge: ပိတ်ထားပါတယ် — built-in safety gate '
          'တစ်ခုတည်း run ပါတယ်။ Windows/Linux/macOS package တွေမှာ '
          'zepa 2.15.0 ကို brain ဘေး ထည့်ပေးထားပါတယ် (macOS: app '
          'Resources ထဲ)။ MM_FREEFALL_ZEPA=off ကလည်း ပိတ်ပါတယ်။',
    );
  }

  String get autoStartBrain =>
      pick('Start brain automatically', 'Brain ကို အလိုအလျောက် စပါ');
  String get autoStartBrainHint => pick(
    'Off by default. When on, if the brain is not running and a '
        'mm-freefall-brain program sits beside this app, the app '
        'starts it and stops it again when the app closes (or '
        'when you turn this off). A brain you started yourself is '
        'never stopped by the app. Nothing is downloaded.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် brain မ run ဘဲ '
        'mm-freefall-brain program က ဒီ app ဘေးမှာ ရှိရင် app က '
        'စပေးပြီး app ပိတ်ချိန် (သို့မဟုတ် ဒါကို ပိတ်ချိန်) '
        'ပြန်ရပ်ပါတယ်။ ကိုယ်တိုင် စထားတဲ့ brain ကို app က '
        'ဘယ်တော့မှ မရပ်ပါ။ ဘာမှ download မလုပ်ပါ။',
  );

  // Provider setup wizard + connection test (v1.0.0).
  String get providerSetup => pick('Provider setup', 'Provider တပ်ဆင်ပါ');
  String get providerSetupHint => pick(
    'Step-by-step: choose Demo, Ollama on this device, or an '
        'OpenAI-compatible provider, test the connection, then '
        'save. Demo needs no key and no internet.',
    'အဆင့်ဆင့်: Demo၊ ဒီစက်က Ollama၊ သို့မဟုတ် '
        'OpenAI-compatible provider ရွေးပါ၊ ချိတ်ဆက်မှု '
        'စမ်းပါ၊ ပြီးရင် သိမ်းပါ။ Demo က key မလို၊ '
        'အင်တာနက် မလိုပါ။',
  );
  String get wizardStepChoose => pick('1. Choose', '၁။ ရွေးပါ');
  String get wizardStepConfigure =>
      pick('2. Set up + test', '၂။ တပ်ဆင် + စမ်းပါ');
  String get wizardStepDone => pick('3. Done', '၃။ ပြီးပါပြီ');
  String get wizardNext => pick('Next', 'နောက်တစ်ဆင့်');
  String get wizardBack => pick('Back', 'နောက်ပြန်');
  String get wizardFinish => pick('Use this provider', 'ဒီ provider သုံးပါ');
  String get testConnection => pick('Test connection', 'ချိတ်ဆက်မှု စမ်းပါ');
  String get testingConnection => pick('Testing…', 'စမ်းနေပါတယ်…');
  String get modelSuggestions => pick(
    'Model suggestions (tap to use)',
    'Model အကြံပြုချက်များ (နှိပ်ပြီး သုံးပါ)',
  );
  String get providerModelsListed => pick(
    'Models your provider listed (tap to use)',
    'Provider ပြထားတဲ့ model များ (နှိပ်ပြီး သုံးပါ)',
  );
  String get wizardKeySecureNote => pick(
    'The API key is saved only in this device\'s secure storage '
        '(Android Keystore, macOS Keychain, Windows protected '
        'storage) when you finish. It is never logged, and the '
        'connection test sends it only to the address above, as '
        'its Authorization header. Leave it empty for Ollama.',
    'API key ကို ပြီးတဲ့အခါ ဒီစက်ရဲ့ လုံခြုံသိမ်းဆည်းမှု '
        '(Android Keystore, macOS Keychain, Windows protected '
        'storage) မှာပဲ သိမ်းပါတယ်။ မှတ်တမ်းမှာ မရေးပါ၊ '
        'ချိတ်ဆက်မှု စမ်းတဲ့အခါ အပေါ်က လိပ်စာဆီပဲ '
        'Authorization အဖြစ် ပို့ပါတယ်။ Ollama ဆို '
        'အလွတ်ထားပါ။',
  );
  String get wizardNoKeyWarning => pick(
    'No API key typed. Most OpenAI-compatible providers need '
        'one — the test will say plainly if this one does.',
    'API key မရိုက်ရသေးပါ။ OpenAI-compatible provider '
        'အများစုက လိုပါတယ် — ဒီ provider လိုရင် စမ်းတဲ့အခါ '
        'ရှင်းရှင်းလင်းလင်း ပြောပါမယ်။',
  );
  String get wizardClearTextKeyWarning => pick(
    'Careful: this address uses plain http, so the API key '
        'would travel unencrypted. Use https unless this is a '
        'server on your own trusted network.',
    'သတိထားပါ: ဒီလိပ်စာက http သုံးလို့ API key က '
        'မကုဒ်ဘဲ သွားပါမယ်။ ကိုယ့်ယုံကြည်ရတဲ့ network က '
        'server မဟုတ်ရင် https သုံးပါ။',
  );
  String get wizardDoneDemo => pick(
    'Demo (offline) will be used: plans and live sessions work '
        'with no key and no internet, and nothing leaves this '
        'device. You can set up a real provider here any time.',
    'Demo (offline) သုံးပါမယ်: အစီအစဉ်နဲ့ live session တွေက '
        'key မလို၊ အင်တာနက် မလိုဘဲ အလုပ်လုပ်ပြီး ဒီစက်က '
        'ဘာမှ မထွက်ပါ။ Provider အစစ်ကို ဒီမှာ အချိန်မရွေး '
        'တပ်ဆင်နိုင်ပါတယ်။',
  );
  String wizardDoneProvider(String kindLabel, String model, String baseUrl) =>
      pick(
        '$kindLabel will be used with model "$model" at $baseUrl. '
            'Your request text goes to that provider when you run '
            'something; a screen image only if you attach it and '
            '"Send screen to model" is on.',
        '$kindLabel ကို model "$model"၊ $baseUrl နဲ့ သုံးပါမယ်။ '
            'တစ်ခုခု လုပ်တဲ့အခါ တောင်းဆိုစာသား အဲဒီ provider '
            'ဆီ သွားပါတယ်။ မျက်နှာပြင်ပုံက တွဲထားပြီး '
            '"မျက်နှာပြင်ကို model ဆီ ပို့ပါ" ဖွင့်ထားမှသာ '
            'သွားပါတယ်။',
      );
  String get wizardTestFirstHint => pick(
    'Tap "Test connection" to check the address and key before '
        'you finish. You can also finish without testing.',
    'မပြီးခင် လိပ်စာနဲ့ key စစ်ဖို့ "ချိတ်ဆက်မှု စမ်းပါ" '
        'နှိပ်ပါ။ မစမ်းဘဲ ပြီးလို့လည်း ရပါတယ်။',
  );

  // Android accessibility onboarding (v1.0.0).
  String get accessibilityTitle =>
      pick('Android accessibility service', 'Android accessibility service');
  String get accessibilityChecking => pick(
    'Checking whether the Mm Freefall accessibility service is '
        'turned on…',
    'Mm Freefall accessibility service ဖွင့်ထားလား '
        'စစ်နေပါတယ်…',
  );
  String get accessibilityOn => pick(
    'ON — Android says the Mm Freefall accessibility service is '
        'enabled, so Drive and Background can click, scroll, '
        'type and use Back/Home for you after you consent.',
    'ဖွင့်ထားပါတယ် — Android က Mm Freefall accessibility '
        'service ဖွင့်ထားတယ်လို့ ပြောလို့ Drive နဲ့ '
        'Background က ခွင့်ပြုပြီးရင် နှိပ်၊ ရွှေ့၊ ရိုက်၊ '
        'Back/Home သုံးပေးနိုင်ပါတယ်။',
  );
  String get accessibilityOnNotBound => pick(
    'ON in Android Settings, but Android has not started the '
        'service yet. If Drive/Background steps fail, turn it '
        'off and on again in Accessibility settings, then tap '
        '"Check again".',
    'Android Settings မှာ ဖွင့်ထားပေမယ့် Android က service '
        'ကို မစရသေးပါ။ Drive/Background အဆင့်တွေ '
        'မအောင်မြင်ရင် Accessibility settings မှာ ပိတ်ပြီး '
        'ပြန်ဖွင့်ပါ၊ ပြီးရင် "ပြန်စစ်ပါ" နှိပ်ပါ။',
  );
  String get accessibilityOff => pick(
    'OFF — Drive and Background will NOT work until you turn '
        'the Mm Freefall accessibility service on. Dry-run, '
        'Guide, planning and instant commands still work.',
    'ပိတ်ထားပါတယ် — Mm Freefall accessibility service '
        'မဖွင့်မချင်း Drive နဲ့ Background အလုပ်မလုပ်ပါ။ '
        'Dry-run, Guide, အစီအစဉ်ချတာနဲ့ အမြန်အမိန့်တွေက '
        'အလုပ်လုပ်ဆဲပါ။',
  );
  String get accessibilityUnknown => pick(
    'Could not check the accessibility service status on this '
        'device. Use the steps below to look in Android '
        'Settings yourself.',
    'ဒီစက်မှာ accessibility service အခြေအနေ စစ်လို့ '
        'မရပါ။ အောက်က အဆင့်တွေနဲ့ Android Settings မှာ '
        'ကိုယ်တိုင် ကြည့်ပါ။',
  );
  String get accessibilitySteps => pick(
    'To turn it on:\n'
        '1. Tap "Open Accessibility settings" below.\n'
        '2. Tap "Installed apps" (on some phones: "Installed '
        'services").\n'
        '3. Tap "Mm Freefall" and turn "Use Mm Freefall" on. '
        'Android may ask you to confirm — that is normal.\n'
        '4. Come back here and tap "Check again".\n'
        'Only you can turn it on; this app cannot do it for you. '
        'To find a button you named it reads visible labels on '
        'this device only; screen content is never sent '
        'anywhere, and typing into a password field is always '
        'refused.',
    'ဖွင့်ဖို့:\n'
        '၁။ အောက်က "Accessibility settings ဖွင့်ပါ" နှိပ်ပါ။\n'
        '၂။ "Installed apps" နှိပ်ပါ (ဖုန်းအချို့မှာ "Installed '
        'services")။\n'
        '၃။ "Mm Freefall" နှိပ်ပြီး "Use Mm Freefall" ဖွင့်ပါ။ '
        'Android က အတည်ပြုခိုင်းနိုင်ပါတယ် — ပုံမှန်ပါ။\n'
        '၄။ ဒီကို ပြန်လာပြီး "ပြန်စစ်ပါ" နှိပ်ပါ။\n'
        'သင်ပဲ ဖွင့်နိုင်ပါတယ်၊ ဒီ app က ဖွင့်ပေးလို့ မရပါ။ '
        'သင်ပြောတဲ့ ခလုတ် ရှာဖို့ မြင်ရတဲ့ အညွှန်းတွေကို '
        'ဒီစက်ထဲမှာပဲ ဖတ်ပါတယ်၊ မျက်နှာပြင် '
        'အကြောင်းအရာကို ဘယ်ကိုမှ မပို့ပါ၊ စကားဝှက်ကွက်ထဲ '
        'ရိုက်တာကို အမြဲ ငြင်းပါတယ်။',
  );
  String get openAccessibilitySettings =>
      pick('Open Accessibility settings', 'Accessibility settings ဖွင့်ပါ');
  String get accessibilityOpenFailed => pick(
    'Android would not open Accessibility settings from here. '
        'Open it yourself: Settings > Accessibility > Installed '
        'apps > Mm Freefall, and turn it on.',
    'Android က ဒီကနေ Accessibility settings ဖွင့်မပေးပါ။ '
        'ကိုယ်တိုင် ဖွင့်ပါ: Settings > Accessibility > '
        'Installed apps > Mm Freefall ကို ဖွင့်ပါ။',
  );
  String get checkAgain => pick('Check again', 'ပြန်စစ်ပါ');
  String accessibilityModeWarning(String modeLabel) => pick(
    'The Mm Freefall accessibility service is OFF, so '
        '$modeLabel steps that click, scroll, type or open apps '
        'will fail until you turn it on in Android Settings > '
        'Accessibility > Installed apps > Mm Freefall. You can '
        'open those settings now, use $modeLabel anyway, or '
        'stay in the current mode.',
    'Mm Freefall accessibility service ပိတ်ထားလို့ နှိပ်၊ '
        'ရွှေ့၊ ရိုက်၊ app ဖွင့်တဲ့ $modeLabel အဆင့်တွေက '
        'Android Settings > Accessibility > Installed apps > '
        'Mm Freefall မှာ မဖွင့်မချင်း မအောင်မြင်ပါ။ အဲဒီ '
        'settings ကို အခု ဖွင့်နိုင်ပါတယ်၊ $modeLabel ကို '
        'ဒီအတိုင်း သုံးနိုင်ပါတယ်၊ သို့မဟုတ် လက်ရှိပုံစံမှာ '
        'နေနိုင်ပါတယ်။',
  );
  String get useModeAnyway => pick('Use anyway', 'ဒီအတိုင်း သုံးပါ');

  // Diagnostics export (v1.0.0).
  String get diagnostics => pick('Diagnostics', 'Diagnostics');
  String get diagnosticsHint => pick(
    'Copy a plain-text report for a bug report: app version, '
        'platform, mode, provider (never the API key), brain / '
        'accessibility status, last error and the last log lines, '
        'redacted. No screen image and no saved history are '
        'included. Nothing is sent anywhere — it goes to your '
        'clipboard only.',
    'Bug report အတွက် စာသားအစီရင်ခံစာ ကူးပါ: app '
        'ဗားရှင်း၊ platform၊ ပုံစံ၊ provider (API key '
        'ဘယ်တော့မှ မပါ)၊ brain / accessibility အခြေအနေ၊ '
        'နောက်ဆုံး အမှားနဲ့ နောက်ဆုံး မှတ်တမ်းကြောင်းများ၊ '
        '[redacted] လုပ်ထား။ မျက်နှာပြင်ပုံနဲ့ သိမ်းထားတဲ့ '
        'မှတ်တမ်း မပါပါ။ ဘယ်ကိုမှ မပို့ပါ — clipboard ဆီပဲ '
        'သွားပါတယ်။',
  );
  String get copyDiagnostics => pick('Copy diagnostics', 'Diagnostics ကူးပါ');
  String get diagnosticsCopied => pick(
    'Diagnostics copied to clipboard (API key not included).',
    'Diagnostics ကို clipboard ဆီ ကူးပြီးပါပြီ (API key မပါ)။',
  );
  String get viewDiagnostics => pick('View', 'ကြည့်ပါ');

  // Voice diagnostics one-tap test (v1.2.0).
  String get testVoice => pick('Test voice', 'အသံ စမ်းပါ');
  String get stopVoiceTest => pick('Stop voice test', 'အသံစမ်းတာ ရပ်ပါ');
  String get voiceTestHint => pick(
    'One tap checks the recognizer, microphone permission and '
        'language, then listens once — say a short phrase. What '
        'it hears is shown here only; nothing is put in the box '
        'and nothing runs.',
    'တစ်ချက်နှိပ်ရုံနဲ့ recognizer၊ မိုက်ခရိုဖုန်း ခွင့်ပြုချက်နဲ့ '
        'ဘာသာကို စစ်ပြီး တစ်ခါ နားထောင်ပါတယ် — တိုတို ပြောပါ။ '
        'ကြားတာကို ဒီမှာပဲ ပြပါတယ်၊ ကွက်ထဲ မထည့်ပါ၊ '
        'ဘာမှ မလုပ်ပါ။',
  );
  String voiceTestListening(String locale) => pick(
    'Listening ($locale) — say a short phrase now. '
        'Tap Stop voice test to cancel.',
    'နားထောင်နေပါတယ် ($locale) — အခု တိုတို ပြောပါ။ '
        'ဖျက်ဖို့ အသံစမ်းတာ ရပ်ပါ ကို နှိပ်ပါ။',
  );
  String voiceTestHeard(String text) => pick(
    'Voice test heard: "$text" — voice works. Nothing was run.',
    'အသံစမ်းမှာ ကြားပါတယ်: "$text" — အသံ အလုပ်လုပ်ပါတယ်။ '
        'ဘာမှ မလုပ်ပါ။',
  );
  String get voiceTestNoSpeech => pick(
    'Voice test heard nothing. Check the microphone permission '
        'and speak closer, then test again — or type instead.',
    'အသံစမ်းမှာ ဘာမှ မကြားပါ။ မိုက်ခရိုဖုန်း ခွင့်ပြုချက်ကို '
        'စစ်ပြီး နီးနီး ပြောပြီး ပြန် စမ်းပါ — သို့မဟုတ် '
        'ရိုက်ပါ။',
  );
  String get voiceTestTimedOut => pick(
    'Voice test timed out after 15 seconds with no result. '
        'The recognizer may be busy or missing a voice for this '
        'language — see the diagnostics line, or type instead.',
    'အသံစမ်းတာ ၁၅ စက္ကန့်အတွင်း ရလဒ် မရဘဲ အချိန်ကုန်သွားပါတယ်။ '
        'Recognizer အလုပ်များနေတာ သို့မဟုတ် ဒီဘာသာအတွက် အသံ '
        'မရှိတာ ဖြစ်နိုင်ပါတယ် — diagnostics ကြောင်းကို ကြည့်ပါ၊ '
        'သို့မဟုတ် ရိုက်ပါ။',
  );
  String get voiceTestCancelled => pick(
    'Voice test cancelled. Nothing was recorded or run.',
    'အသံစမ်းတာ ဖျက်လိုက်ပါတယ်။ ဘာမှ မမှတ်ပါ၊ မလုပ်ပါ။',
  );

  // Routines + background/companion (v1.1.0).
  String get routines => pick('Routines', 'Routine များ');
  String get routinesHint => pick(
    'Save a named list of commands (English or Burmese, one per '
        'line) and run it again with one tap. Each line is an '
        'instant command or an offline Demo request — routines '
        'never call a provider and never send a screen. A run '
        'follows the current mode: Dry-run/Guide only plan, '
        'Background/Drive act after your consent, and every step '
        'passes the safety gate — send, delete, pay, submit and '
        'screenshot still ask first, every run. Password steps '
        'are rejected and never saved. Routines are kept in this '
        "device's secure storage. A routine can have a daily "
        'reminder time: Android shows a notification and the app '
        'shows a due banner, but nothing runs until you tap Run.',
    'အမိန့်စာရင်းကို နာမည်ပေးပြီး သိမ်းထားပါ (အင်္ဂလိပ် သို့မဟုတ် '
        'မြန်မာ၊ တစ်ကြောင်းတစ်ခု)၊ တစ်ချက်နှိပ်ရုံနဲ့ ပြန် '
        'လုပ်နိုင်ပါတယ်။ တစ်ကြောင်းချင်းက အမြန်အမိန့် သို့မဟုတ် '
        'offline Demo တောင်းဆိုချက်ပါ — routine တွေက provider ကို '
        'ဘယ်တော့မှ မခေါ်ပါ၊ မျက်နှာပြင်ကိုလည်း မပို့ပါ။ '
        'လုပ်တဲ့အခါ လက်ရှိပုံစံကို လိုက်ပါတယ်: Dry-run/Guide က '
        'အစီအစဉ်ပဲ ပြတယ်၊ Background/Drive က ခွင့်ပြုပြီးမှ '
        'လုပ်တယ်၊ အဆင့်တိုင်း လုံခြုံရေး စစ်ဆေးမှုကို '
        'ဖြတ်ပါတယ် — send, delete, pay, submit, screenshot က '
        'အကြိမ်တိုင်း အရင် မေးဆဲပါ။ စကားဝှက် အဆင့်တွေကို '
        'ငြင်းပြီး ဘယ်တော့မှ မသိမ်းပါ။ Routine တွေကို ဒီစက်ရဲ့ '
        'လုံခြုံသိမ်းဆည်းမှုမှာ ထားပါတယ်။ Routine တစ်ခုမှာ '
        'နေ့တိုင်း သတိပေးချိန် ထားနိုင်ပါတယ်: Android က '
        'notification ပြပြီး app က due banner ပြပါတယ်၊ '
        'Run မနှိပ်မချင်း ဘာမှ မလုပ်ပါ။',
  );
  String get noRoutines => pick(
    'No routines yet. Tap "New routine" and write one command '
        'per line, for example "open Chrome" then "အောက်ဆင်း".',
    'Routine မရှိသေးပါ။ "Routine အသစ်" နှိပ်ပြီး တစ်ကြောင်း '
        'အမိန့်တစ်ခု ရေးပါ၊ ဥပမာ "open Chrome" ပြီးရင် '
        '"အောက်ဆင်း"။',
  );
  String get newRoutine => pick('New routine', 'Routine အသစ်');
  String get editRoutine => pick('Edit routine', 'Routine ပြင်ပါ');
  String get routineName => pick('Routine name', 'Routine နာမည်');
  String get routineSteps => pick(
    'Steps (one command per line)',
    'အဆင့်များ (တစ်ကြောင်း အမိန့်တစ်ခု)',
  );
  String get routineStepsHint => pick(
    'scroll down\nအောက်ဆင်း\nopen Chrome and search for weather',
    'scroll down\nအောက်ဆင်း\nopen Chrome and search for weather',
  );
  String get saveRoutine => pick('Save routine', 'Routine သိမ်းပါ');
  String get runRoutine => pick('Run', 'လုပ်ပါ');
  String get deleteRoutine => pick('Delete routine', 'Routine ဖျက်ပါ');
  String deleteRoutineBody(String name) => pick(
    'Delete the routine "$name"? This cannot be undone.',
    '"$name" routine ကို ဖျက်မလား? ပြန်ယူလို့ မရပါ။',
  );
  String routineStepsCount(int count) =>
      pick('$count step${count == 1 ? '' : 's'}', 'အဆင့် $count ခု');
  String get importRoutines => pick('Import', 'ထည့်ပါ');
  String get exportRoutines => pick('Export', 'ထုတ်ပါ');
  String get importRoutinesHint => pick(
    'Paste exported routine text. Imported routines are checked '
        'like saved ones (limits, no password steps) and added to '
        'your list; a name that already exists is renamed with a '
        'number. Nothing runs on import.',
    'ထုတ်ထားတဲ့ routine စာသားကို ကူးထည့်ပါ။ ထည့်တဲ့ routine '
        'တွေကို သိမ်းထားတာတွေလိုပဲ စစ်ပါတယ် (ကန့်သတ်ချက်၊ '
        'စကားဝှက် အဆင့် မပါ)၊ စာရင်းထဲ ထည့်ပါတယ်၊ ရှိပြီးသား '
        'နာမည်ဆိုရင် နံပါတ်တပ်ပြီး ပြောင်းပါတယ်။ ထည့်ရုံနဲ့ '
        'ဘာမှ မလုပ်ပါ။',
  );
  String get exportRoutinesHint => pick(
    'Copy this text to keep or share your routines. Anyone '
        'pasting it into Mm Freefall gets the same steps — risky '
        'steps still ask before they run.',
    'Routine တွေ သိမ်းဖို့ သို့မဟုတ် မျှဝေဖို့ ဒီစာသားကို '
        'ကူးပါ။ Mm Freefall ထဲ ကူးထည့်သူက အဆင့်တွေ အတူတူ '
        'ရပါမယ် — အန္တရာယ်ရှိတဲ့ အဆင့်က မလုပ်ခင် မေးဆဲပါ။',
  );
  String get copyRoutines => pick('Copy routines', 'Routine တွေ ကူးပါ');
  String get routinesCopied => pick(
    'Routines copied to clipboard.',
    'Routine တွေ clipboard ဆီ ကူးပြီးပါပြီ။',
  );
  String routinesImported(int count) => pick(
    'Imported $count routine${count == 1 ? '' : 's'}. Nothing was run.',
    'Routine $count ခု ထည့်ပြီးပါပြီ။ ဘာမှ မလုပ်ပါ။',
  );
  String get routinesFull => pick(
    'Routine list is full (20). Delete one before adding another.',
    'Routine စာရင်း ပြည့်နေပါတယ် (၂၀)။ နောက်တစ်ခု မထည့်ခင် တစ်ခု ဖျက်ပါ။',
  );

  // Routine daily reminder (v1.2.0).
  String get routineReminder => pick('Daily reminder', 'နေ့တိုင်း သတိပေးပါ');
  String get routineReminderHint => pick(
    'At this time every day Android shows a notification '
        '(may be a few minutes late) and this app shows a due '
        'banner. The routine never runs by itself — tap Run to '
        'confirm, or dismiss for today.',
    'နေ့တိုင်း ဒီအချိန်မှာ Android က notification ပြပြီး '
        '(မိနစ်အနည်းငယ် နောက်ကျနိုင်ပါတယ်) ဒီ app က due '
        'banner ပြပါတယ်။ Routine က အလိုအလျောက် ဘယ်တော့မှ '
        'မလုပ်ပါ — အတည်ပြုဖို့ Run နှိပ်ပါ၊ သို့မဟုတ် ဒီနေ့အတွက် '
        'ပိတ်ပါ။',
  );
  String routineReminderAt(String time) =>
      pick('Reminds daily at $time', 'နေ့တိုင်း $time မှာ သတိပေးပါတယ်');
  String get routineReminderTime => pick('Reminder time', 'သတိပေးချိန်');
  String routineDueTitle(String name) =>
      pick('Routine due: $name', 'Routine အချိန်ကျပြီ: $name');
  String routineDueBody(String time) => pick(
    'Its daily $time reminder is due. Nothing has run — '
        'tap Run to confirm, or dismiss for today.',
    'နေ့တိုင်း $time သတိပေးချိန် ကျပါပြီ။ ဘာမှ မလုပ်ရသေးပါ — '
        'အတည်ပြုဖို့ Run နှိပ်ပါ၊ သို့မဟုတ် ဒီနေ့အတွက် ပိတ်ပါ။',
  );
  String get dismissForToday => pick('Dismiss for today', 'ဒီနေ့အတွက် ပိတ်ပါ');
  String routineNotificationTitle(String name) =>
      pick('Routine reminder: $name', 'Routine သတိပေးချက်: $name');
  String get routineNotificationBody => pick(
    'Tap to open Mm Freefall and confirm before it runs. '
        'Nothing runs by itself.',
    'Mm Freefall ဖွင့်ပြီး မလုပ်ခင် အတည်ပြုဖို့ နှိပ်ပါ။ '
        'အလိုအလျောက် ဘာမှ မလုပ်ပါ။',
  );

  String get backgroundTitle =>
      pick('Background mode on Android', 'Android မှာ Background ပုံစံ');
  String get autoMinimize => pick(
    'Auto-minimize in Background mode',
    'Background ပုံစံမှာ အလိုအလျောက် ချုံ့ပါ',
  );
  String get autoMinimizeHint => pick(
    'Off by default. When on (Android only), starting a '
        'Background-mode run sends Mm Freefall to the back so it '
        'does not cover the app it is acting in. It stays in '
        'front when a step needs your confirmation (send, '
        'delete, pay, submit, screenshot), so that dialog is '
        'always reachable, and it never minimizes for Dry-run, '
        'Guide, Drive or a live session. Come back from Recents '
        'or the app icon to see the log and Stop.',
    'ပုံမှန် ပိတ်ထားပါတယ်။ ဖွင့်ထားရင် (Android ပဲ) '
        'Background ပုံစံ run စတဲ့အခါ Mm Freefall က နောက်ကို '
        'သွားပြီး လုပ်နေတဲ့ app ကို မဖုံးပါ။ အဆင့်တစ်ခုက '
        'အတည်ပြုချက် လိုရင် (send, delete, pay, submit, '
        'screenshot) ရှေ့မှာပဲ နေပါတယ်၊ အဲဒီ dialog ကို '
        'အမြဲ ရောက်နိုင်အောင်ပါ။ Dry-run, Guide, Drive သို့မဟုတ် '
        'live session အတွက် ဘယ်တော့မှ မချုံ့ပါ။ မှတ်တမ်းနဲ့ '
        'Stop ကြည့်ဖို့ Recents သို့မဟုတ် app icon ကနေ '
        'ပြန်လာပါ။',
  );
  String get autoMinimizeConsentTitle => pick(
    'Auto-minimize — please confirm',
    'အလိုအလျောက် ချုံ့မယ် — အတည်ပြုပါ',
  );
  String get autoMinimizeConsentBody => pick(
    'In Background mode, Mm Freefall will move itself to the '
        'back when a run starts, and carry out the consented '
        'steps in other apps through the accessibility service. '
        'Risky steps still ask first — and when a plan contains '
        'one, the app stays in front so you can answer. '
        'Passwords are always refused.\n\n'
        'While minimized you will not see the step log or the '
        'Stop button. Return from Recents or the app icon any '
        'time; the log shows what ran, and Stop works there. '
        'You can turn this off here at any time.',
    'Background ပုံစံမှာ run စရင် Mm Freefall က နောက်ကို '
        'သွားပြီး ခွင့်ပြုထားတဲ့ အဆင့်တွေကို တခြား app တွေမှာ '
        'accessibility service ကနေ လုပ်ပေးပါမယ်။ '
        'အန္တရာယ်ရှိတဲ့ အဆင့်က အရင် မေးဆဲပါ — အစီအစဉ်မှာ '
        'ပါရင် app က ရှေ့မှာပဲ နေပြီး ဖြေနိုင်ပါတယ်။ '
        'စကားဝှက်ကို အမြဲ ငြင်းပါတယ်။\n\n'
        'ချုံ့ထားချိန်မှာ အဆင့် မှတ်တမ်းနဲ့ Stop ခလုတ်ကို '
        'မမြင်ရပါ။ Recents သို့မဟုတ် app icon ကနေ အချိန်မရွေး '
        'ပြန်လာပါ၊ ဘာလုပ်ခဲ့လဲ မှတ်တမ်းမှာ ပြပြီး Stop က '
        'အဲဒီမှာ အလုပ်လုပ်ပါတယ်။ ဒါကို ဒီမှာပဲ အချိန်မရွေး '
        'ပိတ်နိုင်ပါတယ်။',
  );
  String get autoMinimizeConsentYes =>
      pick('I understand, turn it on', 'နားလည်ပါတယ်၊ ဖွင့်ပါ');
  String get overlayTitle => pick(
    'Overlay permission (draw over other apps)',
    'Overlay ခွင့်ပြုချက် (တခြား app ပေါ် ဆွဲပါ)',
  );
  String get overlayGranted => pick(
    'Allowed — Android says Mm Freefall may draw over other '
        'apps. Turn on the floating companion below to show the '
        'small parachute window.',
    'ခွင့်ပြုထားပါတယ် — Android က Mm Freefall ကို တခြား app '
        'ပေါ် ဆွဲခွင့်ရှိတယ်လို့ ပြောပါတယ်။ Parachute '
        'window သေးသေးလေး ပြဖို့ အောက်က floating companion '
        'ကို ဖွင့်ပါ။',
  );
  String get overlayDenied => pick(
    'Not allowed — Mm Freefall cannot draw over other apps, '
        'so no floating window is shown. The in-app companion '
        'still works, and Background/Drive use the '
        'accessibility service, not an overlay.',
    'ခွင့်မပြုပါ — Mm Freefall က တခြား app ပေါ် ဆွဲလို့ '
        'မရလို့ floating window မပြပါ။ App ထဲက အဖော်က '
        'အလုပ်လုပ်ဆဲဖြစ်ပြီး Background/Drive က overlay '
        'မဟုတ်ဘဲ accessibility service ကို သုံးပါတယ်။',
  );
  String get overlayUnknown => pick(
    'Could not check the overlay permission on this device, '
        'so no floating window is shown.',
    'ဒီစက်မှာ overlay ခွင့်ပြုချက် စစ်လို့ မရလို့ floating '
        'window မပြပါ။',
  );
  String get floatingCompanion =>
      pick('Floating companion (parachute)', 'Floating companion (parachute)');
  String get floatingCompanionHint => pick(
    'Off by default, Android only. When on and the overlay '
        'permission above is allowed, a small parachute window '
        'with the current status floats over other apps. Tap '
        'it to open Mm Freefall; drag it where you like and its '
        'position is remembered next time; its Stop button '
        'stops the run and removes the window. It reads no screen content '
        'and cannot tap anything. Turning this off, or '
        'revoking the permission, removes it at once.',
    'ပုံမှန် ပိတ်ထားပါတယ်၊ Android ပဲ။ ဖွင့်ထားပြီး အပေါ်က '
        'overlay ခွင့်ပြုချက် ရထားရင် လက်ရှိအခြေအနေပြတဲ့ '
        'parachute window သေးသေးလေးက တခြား app ပေါ်မှာ '
        'ပေါ်နေပါမယ်။ Mm Freefall ဖွင့်ဖို့ နှိပ်ပါ၊ ကြိုက်တဲ့နေရာ '
        'ဆွဲထားရင် နောက်တစ်ခါ အဲဒီနေရာမှာ ပြန်ပေါ်ပါမယ်၊ Stop '
        'ခလုတ်က run ကို ရပ်ပြီး window ကို ဖယ်ပါတယ်။ '
        'မျက်နှာပြင် အကြောင်းအရာ မဖတ်ပါ၊ ဘာမှ မနှိပ်နိုင်ပါ။ '
        'ဒါကို ပိတ်ရင် သို့မဟုတ် ခွင့်ပြုချက် ရုပ်သိမ်းရင် '
        'ချက်ချင်း ပျောက်ပါတယ်။',
  );
  String get floatingNeedsPermission => pick(
    'Floating companion needs the overlay permission first. '
        'Open overlay settings, allow "draw over other apps" '
        'for Mm Freefall, come back, then turn it on.',
    'Floating companion အတွက် overlay ခွင့်ပြုချက် အရင် '
        'လိုပါတယ်။ Overlay settings ဖွင့်ပြီး Mm Freefall '
        'အတွက် "တခြား app ပေါ် ဆွဲပါ" ကို ခွင့်ပြုပါ၊ '
        'ပြန်လာပြီး ဖွင့်ပါ။',
  );
  String get floatingShown => pick(
    'Floating companion is showing. Tap it to open Mm '
        'Freefall; Stop removes it.',
    'Floating companion ပြနေပါတယ်။ Mm Freefall ဖွင့်ဖို့ '
        'နှိပ်ပါ၊ Stop က ဖယ်ပါတယ်။',
  );
  String get floatingStopped => pick(
    'Floating companion stopped and removed.',
    'Floating companion ရပ်ပြီး ဖယ်လိုက်ပါတယ်။',
  );
  String get floatingPermissionLost => pick(
    'Overlay permission was revoked, so the floating '
        'companion was removed.',
    'Overlay ခွင့်ပြုချက် ရုပ်သိမ်းလိုက်လို့ floating '
        'companion ကို ဖယ်လိုက်ပါတယ်။',
  );
  String get overlayReady => pick('Ready', 'အဆင်သင့်');
  String get overlayRunning => pick('Running…', 'လုပ်နေပါတယ်…');
  String get overlayPaused => pick('Paused', 'ခဏရပ်ထားပါတယ်');
  String get openOverlaySettings =>
      pick('Open overlay settings', 'Overlay settings ဖွင့်ပါ');
  String get overlayOpenFailed => pick(
    'Android would not open the overlay settings from here. '
        'Open them yourself: Settings > Apps > Mm Freefall > '
        'Draw over other apps (wording varies by phone).',
    'Android က ဒီကနေ overlay settings ဖွင့်မပေးပါ။ '
        'ကိုယ်တိုင် ဖွင့်ပါ: Settings > Apps > Mm Freefall > '
        'Draw over other apps (ဖုန်းအလိုက် စာသား ကွာနိုင်ပါတယ်)။',
  );
  String get companionInAppNote => pick(
    'In-app companion: it shows the current step and where it '
        'would act. On Android the optional floating companion '
        '(off by default) shows the status over other apps.',
    'App ထဲက အဖော်: လက်ရှိ အဆင့်နဲ့ ဘယ်မှာ လုပ်မလဲ '
        'ပြပါတယ်။ Android မှာ ရွေးချယ်နိုင်တဲ့ floating '
        'companion (ပုံမှန် ပိတ်) က အခြေအနေကို တခြား app '
        'ပေါ်မှာ ပြပါတယ်။',
  );

  // First-run checklist + status dashboard + routine templates
  // (v1.3.0).
  String get firstRunTitle =>
      pick('First-run checklist', 'ပထမဆုံး စတင်ရန် စာရင်း');
  String firstRunProgress(int done, int total) =>
      pick('$done of $total done', '$total ခုထဲက $done ခု ပြီးပါပြီ');
  String get firstRunComplete => pick(
    'All set — every checklist step is done. You can dismiss '
        'this card; the status dashboard below keeps showing '
        'accessibility, voice and overlay.',
    'အကုန် အဆင်ပြေပါပြီ — စာရင်းအဆင့်တိုင်း ပြီးပါပြီ။ ဒီကတ်ကို '
        'ပိတ်နိုင်ပါတယ်၊ အောက်က အခြေအနေ dashboard က '
        'accessibility၊ အသံနဲ့ overlay ကို ဆက်ပြနေပါမယ်။',
  );
  String get firstRunOptional => pick('optional', 'ရွေးချယ်နိုင်');
  String get firstRunStepDemo => pick(
    'Try the dry-run demo (nothing on your device is touched)',
    'Dry-run demo စမ်းပါ (စက်မှာ ဘာမှ မထိပါ)',
  );
  String get firstRunStepProvider =>
      pick('Choose Demo or a provider', 'Demo သို့မဟုတ် provider ရွေးပါ');
  String get firstRunStepAccessibility => pick(
    'Turn on the accessibility service (Drive/Background)',
    'Accessibility service ဖွင့်ပါ (Drive/Background)',
  );
  String get firstRunStepVoice => pick('Test voice once', 'အသံ တစ်ခါ စမ်းပါ');
  String get firstRunStepOverlay => pick(
    'Allow the overlay permission (floating companion)',
    'Overlay ခွင့်ပြုချက် ပေးပါ (floating companion)',
  );
  String get firstRunStepRoutine => pick(
    'Save a routine (a template below is enough)',
    'Routine တစ်ခု သိမ်းပါ (အောက်က template ဆိုရင် ရပါပြီ)',
  );
  String get firstRunGo => pick('Go', 'သွားပါ');
  String get firstRunShowChecklist => pick('Show checklist', 'စာရင်း ပြပါ');
  String get firstRunDetails => pick(
    'What leaves the device, voice, permissions and version notes',
    'စက်က ဘာထွက်လဲ၊ အသံ၊ ခွင့်ပြုချက်နဲ့ ဗားရှင်း မှတ်ချက်များ',
  );

  String get statusDashboard => pick('Status dashboard', 'အခြေအနေ dashboard');
  String get statusDashboardHint => pick(
    'Accessibility, voice and overlay at a glance. Refresh '
        're-checks them; nothing here grants a permission — '
        'each button only opens the place where you decide.',
    'Accessibility၊ အသံနဲ့ overlay ကို တစ်ချက်ကြည့်ရုံနဲ့ '
        'မြင်ရပါတယ်။ ပြန်စစ်ပါ က ထပ်စစ်ပေးပါတယ်၊ ဒီမှာ '
        'ခွင့်ပြုချက် ပေးတာ မရှိပါ — ခလုတ်တိုင်းက သင် '
        'ဆုံးဖြတ်ရမယ့်နေရာကိုပဲ ဖွင့်ပေးပါတယ်။',
  );
  String get statusRefresh => pick('Refresh status', 'အခြေအနေ ပြန်စစ်ပါ');
  String get statusVoice => pick('Voice', 'အသံ');
  String get statusOverlay => pick('Overlay', 'Overlay');
  String get statusOn => pick('On', 'ဖွင့်');
  String get statusOff => pick('Off', 'ပိတ်');
  String get statusReady => pick('Ready', 'အဆင်သင့်');
  String get statusChecking => pick('Checking…', 'စစ်နေပါတယ်…');
  String get statusUnknown => pick('Unknown', 'မသိပါ');
  String get statusNotApplicable =>
      pick('Not on this platform', 'ဒီ platform မှာ မပါ');
  String get statusAccessibilityOnDetail => pick(
    'Enabled — Drive/Background can act after you consent.',
    'ဖွင့်ထားပါတယ် — ခွင့်ပြုပြီးရင် Drive/Background '
        'လုပ်ပေးနိုင်ပါတယ်။',
  );
  String get statusAccessibilityNotBoundDetail => pick(
    'On in Settings, not started yet. If steps fail, toggle '
        'it off and on, then refresh.',
    'Settings မှာ ဖွင့်ထားပေမယ့် မစရသေးပါ။ အဆင့်တွေ '
        'မအောင်မြင်ရင် ပိတ်ပြီး ပြန်ဖွင့်ကာ ပြန်စစ်ပါ။',
  );
  String get statusAccessibilityOffDetail => pick(
    'Off — Dry-run/Guide still work; Drive/Background need it.',
    'ပိတ်ထားပါတယ် — Dry-run/Guide ရဆဲပါ၊ '
        'Drive/Background အတွက် လိုပါတယ်။',
  );
  String get statusAccessibilityNaDetail => pick(
    'Android only. This platform uses its own route — see the '
        'platform note and brain card.',
    'Android ပဲ။ ဒီ platform က ကိုယ်ပိုင်လမ်းကြောင်း '
        'သုံးပါတယ် — platform မှတ်ချက်နဲ့ brain ကတ်ကို ကြည့်ပါ။',
  );
  String statusVoiceReadyDetail(bool tested) => pick(
    tested
        ? 'Voice test heard you — Talk is ready. Words fill '
              'the box; you check them and tap Run.'
        : 'Talk can listen here. Test voice once to check the '
              'recognizer and microphone.',
    tested
        ? 'အသံစမ်းမှာ ကြားပြီးပါပြီ — Talk အဆင်သင့်ပါ။ '
              'စာက ကွက်ထဲ ဝင်ပြီး စစ်ပြီး Run နှိပ်ရပါတယ်။'
        : 'Talk နားထောင်နိုင်ပါတယ်။ Recognizer နဲ့ '
              'မိုက်ခရိုဖုန်း စစ်ဖို့ အသံ တစ်ခါ စမ်းပါ။',
  );
  String get statusVoiceListeningDetail =>
      pick('Listening now…', 'အခု နားထောင်နေပါတယ်…');
  String get statusVoiceNaDetail => pick(
    'No voice route on this platform yet — typing always works.',
    'ဒီ platform မှာ အသံလမ်းကြောင်း မရသေးပါ — '
        'ရိုက်တာက အမြဲ ရပါတယ်။',
  );
  String statusOverlayDetail({required bool granted, required bool showing}) =>
      pick(
        showing
            ? 'Floating companion is showing. Drag it where you '
                  'like — its position is remembered.'
            : granted
            ? 'Allowed. Turn on the floating companion in the '
                  'background card to show it; drag position is '
                  'remembered.'
            : 'Not allowed — no floating window. The in-app '
                  'companion still works.',
        showing
            ? 'Floating companion ပြနေပါတယ်။ ကြိုက်တဲ့နေရာ '
                  'ဆွဲထားပါ — နေရာကို မှတ်ထားပါမယ်။'
            : granted
            ? 'ခွင့်ပြုထားပါတယ်။ ပြဖို့ background ကတ်မှာ '
                  'floating companion ဖွင့်ပါ၊ ဆွဲထားတဲ့နေရာကို '
                  'မှတ်ထားပါမယ်။'
            : 'ခွင့်မပြုပါ — floating window မပြပါ။ App ထဲက '
                  'အဖော်က အလုပ်လုပ်ဆဲပါ။',
      );
  String get statusOverlayNaDetail => pick(
    'Android only. The in-app companion preview still shows '
        'where each step would act.',
    'Android ပဲ။ App ထဲက အဖော်မြင်ကွင်းက အဆင့်တိုင်း '
        'ဘယ်မှာ လုပ်မလဲ ပြဆဲပါ။',
  );

  String get routineTemplates =>
      pick('Routine templates', 'Routine template များ');
  String get routineTemplatesHint => pick(
    'Tap one to save it as a routine in this language. '
        'Nothing runs when you add it — edit it, add a daily '
        'reminder, or run it when you are ready.',
    'ဒီဘာသာနဲ့ routine အဖြစ် သိမ်းဖို့ တစ်ခုကို နှိပ်ပါ။ '
        'ထည့်ရုံနဲ့ ဘာမှ မလုပ်ပါ — ပြင်ပါ၊ နေ့တိုင်း '
        'သတိပေးချိန် ထည့်ပါ၊ သို့မဟုတ် အဆင်သင့်ဖြစ်မှ လုပ်ပါ။',
  );
  String routineTemplateAdded(String name) => pick(
    'Template saved as routine "$name". Nothing was run.',
    'Template ကို "$name" routine အဖြစ် သိမ်းပြီးပါပြီ။ '
        'ဘာမှ မလုပ်ပါ။',
  );

  String modeExplanation(String modeName) => switch (modeName) {
    'dryRun' => pick(
      'Dry-run: plans the steps and shows them. Nothing on your device is touched.',
      'Dry-run: အဆင့်တွေကိုပဲ ပြပါတယ်။ စက်မှာ ဘာမှ မထိပါ။',
    ),
    'guide' => pick(
      'Guide: like Dry-run, plus the companion preview shows where each step would act, so you can do it yourself.',
      'Guide: Dry-run လိုပဲ၊ အဖော်မြင်ကွင်းက ဘယ်နေရာမှာ လုပ်မလဲ ပြပါတယ်။ ကိုယ်တိုင် လုပ်နိုင်ပါတယ်။',
    ),
    'background' => pick(
      'Background: after you consent, it carries out the steps while you use other apps. Risky steps still ask first. Stop anytime.',
      'Background: ခွင့်ပြုပြီးရင် တခြား app သုံးနေချိန် အဆင့်တွေ လုပ်ပေးပါတယ်။ အန္တရာယ်ရှိတဲ့ အဆင့်က အရင် မေးပါတယ်။ အချိန်မရွေး ရပ်နိုင်ပါတယ်။',
    ),
    _ => pick(
      'Drive: after you consent, it carries out the steps one by one with this app in front. Risky steps still ask first. Stop anytime (Esc pauses, Esc twice stops, on desktop).',
      'Drive: ခွင့်ပြုပြီးရင် ဒီ app ရှေ့မှာထားပြီး အဆင့်တွေ တစ်ခုချင်း လုပ်ပါတယ်။ အန္တရာယ်ရှိတဲ့ အဆင့်က အရင် မေးပါတယ်။ အချိန်မရွေး ရပ်နိုင်ပါတယ် (desktop မှာ Esc ခဏရပ်၊ Esc နှစ်ခါ ရပ်)။',
    ),
  };
}
