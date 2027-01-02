# Mm Freefall

**ပြောလိုက်၊ သူ နှိပ်ပေးမယ်။** macOS, Windows, Android အတွက်
voice + screen agent — model ကြိုက်တာနဲ့ သုံးလို့ရတယ်၊ model မရှိလည်း ရတယ်။

[English](README.md) · [Plan](docs/PLAN.md) · [Safety](docs/SAFETY.md) ·
[Privacy](docs/PRIVACY.md) · [Platforms](docs/PLATFORMS.md)

[Freefall](https://github.com/walidboulanouar/freefall) (MIT) ကို
ref ယူပြီး **Flutter + Go + Rust + Zepa** နဲ့ အစကနေ ကိုယ်ပိုင်
ပြန်ဆောက်ထားတာ။ Freefall code ကို copy မယူထားဘူး။

| အပိုင်း | Tech | လုပ်ဆောင်ချက် |
| --- | --- | --- |
| App | **Flutter** | Android / Windows / macOS တစ်ခု တည်း — modes, မေး/ပြော, step log, companion preview, မြန်မာ/English UI |
| Brain | **Go** | Local server + CLI — provider gateway, planner, decider, desktop executor |
| Core | **Rust** | Safety gate, command protocol, instant grammar (EN+MM), decider, timing log |
| Packs | **Zepa** (`.zp`) | ပြင်လို့ရတဲ့ rule packs — instant commands, safety policy, per-app notes |
| Android | Kotlin AccessibilityService | နှိပ် / swipe / back / home / recents — ကိုယ်တိုင် ဖွင့်ပေးမှ အလုပ်လုပ်တယ် |

## App ပုံများ

App အစစ်ရဲ့ Flutter UI ကိုပဲ render လုပ်ထားတာ (golden capture,
welcome card ပိတ်ပြီး၊ desktop က brain မစရသေးတဲ့ ပထမအကြိမ်
အခြေအနေ)။ Phone layout က Android capability set၊ desktop က
macOS set။ ပြန်ထုတ်ရန်
`flutter test tool/showcase_capture_test.dart --update-goldens`။

| Desktop, light — dry-run demo step log | Desktop, dark — home |
| --- | --- |
| [![Desktop light](docs/assets/showcase-desktop-light.png)](docs/assets/showcase-desktop-light.png) | [![Desktop dark](docs/assets/showcase-desktop-dark.png)](docs/assets/showcase-desktop-dark.png) |

<p>
  <a href="docs/assets/showcase-phone-light.png"><img src="docs/assets/showcase-phone-light.png" width="260" alt="Phone, light, English UI"></a>
  <a href="docs/assets/showcase-phone-dark.png"><img src="docs/assets/showcase-phone-dark.png" width="260" alt="Phone, dark, မြန်မာ UI"></a>
</p>

Phone, light (English) နဲ့ phone, dark (မြန်မာ UI)။ Light/dark က
system အတိုင်း လိုက်တယ်။

## အမြန် စသုံးရန်

1. [Releases](https://github.com/hidecard/mm-freefall/releases) ကနေ
   download လုပ်ပါ — Android split-per-ABI APK (download ပိုသေးတယ်၊
   universal APK မရှိတော့ပါ): ဖုန်းအများစုအတွက်
   `mm-freefall-android-arm64-v8a.apk` အရင် စမ်းပါ၊ ဖုန်းအဟောင်း
   32-bit အတွက် `armeabi-v7a`၊ emulator အတွက် `x86_64`။
   Windows zip / macOS zip / Linux tar.gz လည်း ရတယ်။
   `SHA256SUMS` နဲ့ စစ်ပါ။
2. App ဖွင့်ပါ။ **Dry-run** နဲ့ စတယ် — ဘာမှ မနှိပ်ဘူး၊ ဘာမှ မပို့ဘူး။
   **See it work** နှိပ်ပြီး offline demo ကြည့်ပါ။
3. **Instant command** စမ်းပါ (model မလို၊ key မလို၊ network မလို):
   `အောက်ဆင်း`, `အပေါ်တက်`, `နောက်ပြန်`, `Chrome ဖွင့်`,
   `scroll down`, `press ctrl+t`, `again`။
4. တကယ် လုပ်စေချင်ရင် **Background** ဒါမှမဟုတ် **Drive** ရွေးပါ၊
   consent dialog ဖတ်ပါ၊ platform permission တစ်ခုပေးပါ
   ([Platforms](docs/PLATFORMS.md))။ အန္တရာယ်ရှိတဲ့ step တွေက
   အမြဲ အရင်မေးတယ်။ Stop ခလုတ် အမြဲရှိတယ်။
5. Model သုံးချင်ရင် Settings မှာ OpenAI-compatible ဒါမှမဟုတ်
   Ollama local ရွေး၊ base URL + model + key ထည့်ပါ။

Build တွေ unsigned မို့ ပထမအကြိမ် warning ပေါ်မယ် —
Android: unknown sources ခွင့်ပြု၊ Windows: More info → Run anyway၊
macOS: right-click → Open။

## Modes

| Mode | အလုပ်လုပ်ပုံ |
| --- | --- |
| **Dry-run** (default) | Step တွေ plan ဆွဲပြီး ပြတယ်။ ဘာမှ မနှိပ်ဘူး။ |
| **Guide** | ရှင်းပြပြီး companion preview မှာ ထောက်ပြတယ်။ မလုပ်ဘူး။ |
| **Background** | Consent ပေးပြီးရင် executor နဲ့ လုပ်တယ်။ Risky step မေးတုန်းပဲ။ |
| **Drive** | ရှေ့မှာတင် step တစ်ခုချင်း လုပ်တယ်၊ Stop အမြဲရှိတယ်။ |

## v1.3.0 မှာ ပါတာ

- **zepa 2.15.0 ကို Windows, Linux, macOS သုံးခုလုံးမှာ ထည့်ပေးထားပါတယ် (v1.3.0)** —
  zepa v2.15.0 မှာ macOS ARM64 binary ပါလာလို့ macOS package
  မှာလည်း pinned binary + `policy-decision.zp` ကို
  `Contents/Resources/zepa` ထဲ brain ဘေး ထည့်ပေးထားပါတယ်
  (pin ကို 2.14.0 → 2.15.0 အကုန် မြှင့်ထားတယ်)။ Bundle
  တိုင်းကို release workflow မှာ release `.sha256` နဲ့ SHA-256
  စစ်ပြီးမှ သုံးပြီး OS တိုင်းမှာ smoke test (version +
  confirm/refuse verdict) လုပ်ပါတယ်။ Brain က အတွဲကို
  အလိုအလျောက် တွေ့တယ် (source: bundled)၊
  `MM_FREEFALL_ZEPA_BIN`/`PACK` ကိုယ်တိုင် သတ်မှတ်ရင်
  ဦးစားပေးတယ် (source: env)၊ `MM_FREEFALL_ZEPA=off` နဲ့
  ပိတ်နိုင်ဆဲ၊ bridge က ပိုတင်းကျပ်အောင်ပဲ လုပ်နိုင်ဆဲ —
  လုပ်ဆောင်ခွင့် အသစ် မရှိပါ။ Intel Mac မှာ ပါလာတဲ့ အတွဲ
  မရှိပါ (upstream macOS asset က ARM64)၊ env အတွဲ
  မသတ်မှတ်ရင် built-in gate တစ်ခုတည်း run ပါတယ်။

## v1.2.0 မှာ ပါတာ

- **Overlay + schedule စည်းမျဉ်း၊ routine import (v1.2.0)** —
  Overlay က **ကိုယ်တိုင် ဖွင့်မှသာ ပြတဲ့/ထိန်းတဲ့ မျက်နှာပြင်
  သက်သက်**ဖြစ်ပြီး OS overlay permission လိုပါတယ်: ငြင်းထားရင်
  သို့မဟုတ် မသိရင် floating window မပြပါ (app ထဲက အဖော်ပဲ
  ရှိမယ်)၊ ခွင့်ပြုထားတယ်လို့ မှန်းမယူပါ။ Overlay ပြတာ၊
  ဖျောက်တာ၊ အချိန်ကုန်တာက **ခွင့်ပြုတာ မဟုတ်ပါ**၊
  အန္တရာယ်ရှိတဲ့ step ကို ဘယ်တော့မှ အတည်မပြုပါ၊ အဖြေမပေးတာက
  ဟုတ်ကဲ့ မဟုတ်ပါ။ **Schedule က သတိပေးရုံပဲ ဖြစ်ပြီး
  ဘယ်တော့မှ အလိုအလျောက် မစပါ**: အချိန်ရောက်ရင် မေးရုံပဲ
  မေးနိုင်တယ်၊ လွတ်သွားရင်/လျစ်လျူရှုရင် ဘာမှ မလုပ်ဘဲ နောက်မှ
  လိုက်မလုပ်ပါ၊ schedule ဖန်တီးတာကလည်း ခွင့်ပြုတာ မဟုတ်ပါ။
  Run ရင် အခု ကိုယ်တိုင် အတည်ပြုရပြီး mode အသစ် ရွေးကာ step
  တိုင်းကို safety gate ဖြတ်ရမယ်၊ အန္တရာယ်ရှိတဲ့ step တွေက
  ထပ်မေးပါတယ်။ Go brain က စည်းမျဉ်း အတူတူကို
  `GET /v1/policy/overlay-schedule` မှာ ဖတ်ရုံပဲ ပြတယ်
  (schedule မသိမ်းပါ၊ overlay မဆွဲပါ)၊
  **`POST /v1/routines/import`** လည်း ပါလာပါတယ်: version-1
  export ကို routine တိုင်း ပြန်စစ်ပြီး export ထဲက id, risk,
  အရေအတွက်နဲ့ `needs_confirmation` များကို မယုံဘဲ ပြန်တွက်တယ်၊
  လျှို့ဝှက်ချက်/ငြင်းတဲ့ step တစ်ခု၊ နာမည်တူတာ သို့မဟုတ်
  cap ကျော်တာ ပါရင် **ဘာမှ မသိမ်းပါ** (atomic)။ Import
  လုပ်တာက မ� run ပါ၊ အချိန်သတ်မှတ်လည်း မလုပ်ပါ။ Rust
  (`overlay_schedule`, `overlay-schedule-demo`; `routine` import)
  နဲ့ Zepa (`zepa/overlay-schedule.zp` + `zepa/routines.zp`၊
  pack စုစုပေါင်း ၁၅ ခု) မှာလည်း အတူတူပဲ ရှိပါတယ်။

## v1.1.0 မှာ ပါတာ

- **Routine များ (v1.1.0)** — နာမည်နဲ့ သိမ်းထားတဲ့ command
  အစီအစဉ်များ၊ တစ်ချက် နှိပ်ပြီး ပြန် run လို့ ရတယ်။ App ထဲမှာ
  instant/Demo စာကြောင်းများကို OS secure storage ထဲ သိမ်းပြီး
  plain-text import/export ရတယ် (provider မခေါ်ပါ၊ screen မပို့ပါ)။
  Go brain က စည်းမျဉ်း အတူတူကို local API အဖြစ် မှန်ထိုးပြတယ်
  (`POST/GET/DELETE /v1/routines`၊ `POST /v1/routines/validate` က
  မသိမ်းဘဲ စစ်ပေးတယ်၊ `GET /v1/routines/export?format=json|text`):
  ကိုယ်တိုင် သိမ်းမှသာ ရှိပြီး brain ဘက်က **memory ထဲမှာပဲ** ရှိတယ်
  (brain ရပ်ရင် ပျောက်တယ်၊ routine
  အများဆုံး ၂၀ ခု၊ တစ်ခုကို step အများဆုံး ၂၀၊ book ပြည့်ရင်
  တစ်ခုကို တိတ်တိတ် မဖျက်ဘဲ ငြင်းတယ်၊ နာမည်တူရင် conflict)။
  Step တိုင်းကို သိမ်းချိန်မှာ safety gate နဲ့ စစ်တယ်: လျှို့ဝှက်ချက်
  ပုံစံများနဲ့ gate ငြင်းတဲ့ step ပါရင် သိမ်းတာ တစ်ခုလုံး ငြင်းတယ်
  (လျှို့ဝှက်ချက်ကို ဘယ်တော့မှ မသိမ်းပါ)၊ အန္တရာယ်ရှိတဲ့ step
  (ပို့/ဖျက်/ငွေပေး/submit၊ screenshot) ပါရင် `needs_confirmation`
  လို့ မှတ်ထားတယ်။ **သိမ်းတာက ခွင့်ပြုတာ မဟုတ်ပါ၊ အချိန်သတ်မှတ်လည်း
  မလုပ်ပါ** — routine endpoint တစ်ခုမှ မ� run ပါ၊ run ရင် `POST
  /v1/execute` ကနေ mode နဲ့ အတည်ပြုချက်ကို အသစ် ပြန်မေးပြီး gate
  က အရင် စစ်တယ်။ Export က data သက်သက်ဖြစ်ပြီး ရိုက်ထည့်စာသား
  ပါလို့ သတိထားပြီး မျှဝေပါ။ Rust (`routine`, `routine-demo`) နဲ့
  Zepa (`zepa/routines.zp`) မှာလည်း
  အတူတူပဲ ရှိပါတယ်။

- **Android အသံ error 5 အမြစ်ပြင်ဆင်မှု (v1.0.1)** — recognizer
  intent မှာ standard extras ပဲ ပို့တော့တယ် (language model၊
  language၊ partials၊ max results)။ အရင် calling-package /
  language-preference extras တွေကို Xiaomi/Google speech
  service တချို့က အင်္ဂလိပ်/မြန်မာ နှစ်မျိုးလုံးမှာ
  ERROR_CLIENT (5) နဲ့ ငြင်းပါတယ်။ တစ်ခါ ပြန်စမ်းပြီးလို့မှ
  error 5 / recognizer busy ထပ်လာရင် — သို့မဟုတ် recognition
  service မရှိရင် — **system voice dialog**
  (`ACTION_RECOGNIZE_SPEECH`) က အဲဒီ locale နဲ့ပဲ အလိုအလျောက်
  ပွင့်ပြီး စာသားက ask field ထဲ ဝင်ပါတယ် (ပိတ်လိုက်တာ /
  dialog app မရှိတာ တွေကို EN/MM ရှင်းရှင်း ပြတယ်၊ code
  သက်သက် မပြပါ)။ ကူးနိုင်တဲ့ diagnostics မှာ recognizer
  component၊ system dialog component နဲ့ မိုက်ခရိုဖုန်း
  ခွင့်ပြုချက် အခြေအနေပါ ပါလာပါတယ်။


- **v1.0 diagnostics + consistency audit (v1.0.0)** — Go brain
  `doctor` (နဲ့ `GET /v1/doctor`) အဆုံးမှာ **v1.0 checklist**
  ပါလာပါတယ်: version, planner, listen address, executor,
  screen capture, whisper, Zepa bridge, safety gate, history,
  update check တစ်ခုချင်းစီကို `ready` / `action_needed` /
  `optional` / `not_available` လို့ ရှင်းရှင်း ပြပါတယ်။
  Rust (`diagnostics` module) နဲ့ Zepa (`zepa/diagnostics.zp`၊
  pack စုစုပေါင်း ၁၃ ခု) မှာလည်း အတူတူပဲ ရှိပါတယ်။ Platform
  limit အဟောင်းတွေကိုလည်း ပြင်ထားပါတယ်: Linux screen/
  execution က brain ကနေ (scrot/xdotool)၊ Windows/Linux အသံက
  စက်ထဲမှာ မှတ်တမ်းတင်ပြီး brain ကနေ whisper နဲ့ စာသားပြောင်း
  ပါတယ်။ v1.0 မှာ လုပ်ဆောင်နိုင်စွမ်း အသစ် မပါပါ၊ gate/mode/
  consent စည်းမျဉ်းတွေ မပြောင်းပါ။

- **Demo live + Android အသံ ပြင်ဆင်မှု (v0.9.1)** — ပထမဆုံး ဖွင့်ချိန်မှာ
  Demo ကို ရွေးထားပြီး **အလုပ်လုပ်ပုံ ကြည့်ပါ** ခလုတ်နဲ့ "API key မလို"
  မှတ်ချက် (EN/MM) ပြပါတယ်။ Demo က **live session ကို offline အပြည့်အဝ**
  လုပ်ပါတယ်: အမြန်အမိန့်တွေ အရင်၊ ပြီးရင် Demo planner၊ ရိုက်/ပြော အလှည့်၊
  Demo (offline) လို့ ရှင်းရှင်း ပြပါတယ်။ တွဲထားတဲ့ မျက်နှာပြင်က
  အကြိုမြင်ဖို့ပဲ၊ မပို့ပါ။ အသံ မရရင် session မရပ်ဘဲ ရိုက်တဲ့ အလှည့်
  ဖြစ်သွားပါတယ်။ Android အသံ: SpeechRecognizer ကို session တိုင်း
  destroy/recreate လုပ်တယ်၊ မိုက်ခရိုဖုန်း ခွင့်ပြုချက်နဲ့ recognizer
  ရှိမရှိ အရင် စစ်တယ်၊ ERROR_CLIENT (5) ကို တစ်ခါ ပြန်စမ်းတယ်၊
  အမှားဖြစ်ရင် code ပဲ မပြဘဲ အကြောင်းရင်း (မိုက်ခရိုဖုန်း ခွင့်ပြုချက် /
  recognizer အလုပ်ရှုပ် / မြန်မာအသံ မရှိ) ကို EN/MM ပြောပါတယ်။
  မြန်မာ device locale ဆို UI က မြန်မာလို စပါတယ်။

- **Zepa ပုံမှန် ဖွင့်ထားပြီး + Android ပိုသေး (v0.9)** — Windows/Linux
  desktop package တွေမှာ zepa 2.14.0 (SHA-256 စစ်ပြီး) နဲ့
  `zepa/policy-decision.zp` ကို Go brain ဘေး ထည့်ပေးထားလို့
  escalate-only policy bridge က ပုံမှန် ဖွင့်ထားပါတယ် (source:
  bundled)။ `MM_FREEFALL_ZEPA_BIN`/`PACK` ကိုယ်တိုင် သတ်မှတ်ရင်
  အဲဒါ ဦးစားပေးတယ် (source: env)၊ `MM_FREEFALL_ZEPA=off` နဲ့
  ပိတ်နိုင်တယ် (source: off)။ Doctor, `/health`, app brain card
  မှာ status + source ပြတယ်။ (v0.9 တုန်းက macOS မှာ zepa
  ပါမလာပါ — zepa 2.14.0 အတွက် macOS binary မရှိခဲ့ပါ၊
  v1.3.0 ကစပြီး zepa 2.15.0 ကို Windows/Linux/macOS
  သုံးခုလုံးမှာ ထည့်ပေးထားပါတယ်၊ အပေါ်မှာ ကြည့်ပါ။) Android က
  split-per-ABI APK (arm64-v8a / armeabi-v7a / x86_64) ဖြစ်လို့
  download ပိုသေးတယ်။ ဖုန်း 390px မှာ mode "Background" စာလုံး
  မကွဲတော့ပါ။

- Instant commands English + မြန်မာ၊ model/key/network မလို
- Offline Demo planner — request ကို step plan အဖြစ် မြင်ရတယ်
- Model ကြိုက်တာ — OpenAI-compatible / OpenRouter / Ollama local
- Safety gate — ပို့/ဖျက်/ငွေပေး/submit ဆို အရင်မေးတယ်၊
  **password ရိုက်တာကို အမြဲ ငြင်းတယ်**
- Desktop executor (Go brain) — macOS Accessibility, Windows SendKeys
- Android AccessibilityService — tap/swipe/back/home/recents
- Step log အပြည့်အစုံ၊ မြန်မာ/English UI၊ light/dark system အတိုင်း
- **Voice (v0.2)** — Android/macOS push-to-talk၊ မြန်မာ my-MM + English၊
  ပြောတာ field ထဲ ဝင်တယ်၊ ကိုယ်စစ်ပြီးမှ Run နှိပ်ရတယ် (auto မလုပ်ဘူး)
- **Screen attach (v0.2)** — consent + preview နဲ့ တစ်ပုံဖမ်းပြီး
  toggle ON မှ model ဆီ ပို့တယ် (default OFF)
- **Secure key storage (v0.2)** — API key က OS secure storage ထဲမှာ
- **Live mode (v0.3, Demo live v0.9.1)** — voice + screen session, consent အရင်၊ Esc နှစ်ခါ ရပ်။ Demo live က offline အပြည့်အဝ (API key မလို)
- **Decision + per-app notes + bench (v0.3)** — step တိုင်း စစ်တယ်၊
  app note က planner ကိုပဲ လမ်းညွှန်တယ်၊ confirm မပိတ်နိုင်
- **MCP server (v0.3)** — တခြား agent တွေ gate ဖြတ်ပြီး သုံးလို့ရတယ်
- **History + pack အသစ်များ + Zepa bridge (v0.8)** — Go brain မှာ opt-in history (`save_history: true` သို့မဟုတ် `POST/GET/DELETE /v1/history`): မူလ ပိတ်ထား၊ memory ထဲမှာပဲ၊ လျှို့ဝှက်ချက် ပုံစံများ မသိမ်းခင် ဖျက်ထား၊ နောက်ဆုံး ၂၀ ခု။ Seed pack အသစ် ၃ ခု (`developer-tools`, `study-focus`, `accessibility-basics`; စုစုပေါင်း ၆ ခု၊ entry ၁၆၃ ခု)။ Brain-Zepa bridge (v0.8 မှာ env opt-in၊ v0.9 ကစပြီး Windows/Linux မှာ ပါလာပြီး ပုံမှန် ဖွင့်): built-in gate အရင် အမြဲ run ပြီး Zepa က ပိုတင်းကျပ်အောင်ပဲ လုပ်နိုင်တယ်၊ အားနည်းအောင် ဘယ်တော့မှ မလုပ်ပါ။
- **Update check + voice wav စစ်ဆေးမှု (v0.7)** — `update-check` က GitHub latest release ကို မေးပြီး version နှိုင်းကာ asset နာမည် ပြတယ်၊ **ဘာမှ download/install မလုပ်ပါ** (SHA256SUMS နဲ့ ကိုယ်တိုင် စစ်ပါ)။ `/v1/transcribe` က wav header စစ်ပြီး sample rate/channels/ကြာချိန် ပြန်ပြတယ် (16 kHz mono အကောင်းဆုံး)၊ `doctor` က whisper အခြေအနေ ရှင်းရှင်း ပြောတယ်။
- **Continuous screen + private mode (v0.6)**
- **Linux execution + Android နာမည်နဲ့နှိပ်/ရိုက် + TTS (v0.5)**
- **Linux + iOS guide-only + pack registry (v0.4)**

## အမှန်အတိုင်း ကန့်သတ်ချက် (v1.3.0)

- Voice က Android + macOS native recognizer (မြန်မာ ရမရက
  စက်ပေါ်မူတည်)၊ Windows/Linux က မိုက်ခရိုဖုန်းကို စက်ထဲမှာ
  မှတ်တမ်းတင်ပြီး brain ကနေ whisper နဲ့ စာသားပြောင်းတယ်
  (brain + whisper run ထားဖို့ လိုတယ်)၊ ဒါမှမဟုတ် စာရိုက်ပါ။
- Screen attach က တစ်ပုံချင်းပဲ၊ continuous change-gated
  frame က Live session ထဲမှာ run တယ်။
- Update check က စစ်ရုံပဲ (auto download/install မရှိ)၊ build တွေ unsigned ပါ။
- App routine များက OS secure storage ထဲ ရှိတယ်၊ brain routine
  book ကတော့ memory ထဲမှာပဲ ရှိလို့ brain restart လုပ်ရင်
  ပျောက်တယ် (အရင် export လုပ်ထားပြီး
  `POST /v1/routines/import` က step တိုင်းကို ပြန်စစ်ပြီးမှ
  သိမ်းပါတယ်)။ Schedule က သတိပေးရုံပဲ ဖြစ်တယ် —
  trigger/auto-run ဘယ်မှာမှ မရှိပါ — overlay အတွက် OS
  permission လိုပြီး ငြင်းထားရင်/မသိရင် app ထဲက အဖော်ပဲ
  ရှိမယ်။
- Bundled zepa 2.15.0 က Windows/Linux/macOS သုံးခုလုံး ရတယ်
  (macOS ARM64 asset၊ Intel Mac မှာ ပါလာတဲ့ အတွဲ မရှိပါ)။
  `MM_FREEFALL_ZEPA=off` နဲ့ ပိတ်နိုင်ပြီး bridge က gate ကို
  အားနည်းအောင် ဘယ်တော့မှ မလုပ်ပါ။

Roadmap: [docs/ROADMAP.md](docs/ROADMAP.md) · Plan အပြည့်အစုံ:
[docs/PLAN.md](docs/PLAN.md)

## License

MIT — [LICENSE](LICENSE) ကြည့်ပါ။
