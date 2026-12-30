/// Simple in-code English / Burmese strings. Default is English; the toggle
/// in the app bar switches the main labels to Burmese.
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
  String get examples => pick('Try an instant command', 'အမြန် အမိန့် စမ်းပါ');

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
      'Drive: after you consent, it carries out the steps one by one with this app in front. Risky steps still ask first. Stop anytime (Esc on desktop).',
      'Drive: ခွင့်ပြုပြီးရင် ဒီ app ရှေ့မှာထားပြီး အဆင့်တွေ တစ်ခုချင်း လုပ်ပါတယ်။ အန္တရာယ်ရှိတဲ့ အဆင့်က အရင် မေးပါတယ်။ အချိန်မရွေး ရပ်နိုင်ပါတယ် (desktop မှာ Esc)။',
    ),
  };
}
