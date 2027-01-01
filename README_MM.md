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

## အမြန် စသုံးရန်

1. [Releases](https://github.com/hidecard/mm-freefall/releases) ကနေ
   download လုပ်ပါ — Android APK / Windows zip / macOS zip။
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

## v0.8.0 မှာ ပါတာ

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
- **Live mode (v0.3)** — voice + screen session, consent အရင်၊ Esc နှစ်ခါ ရပ်
- **Decision + per-app notes + bench (v0.3)** — step တိုင်း စစ်တယ်၊
  app note က planner ကိုပဲ လမ်းညွှန်တယ်၊ confirm မပိတ်နိုင်
- **MCP server (v0.3)** — တခြား agent တွေ gate ဖြတ်ပြီး သုံးလို့ရတယ်
- **History + pack အသစ်များ + Zepa bridge (v0.8)** — Go brain မှာ opt-in history (`save_history: true` သို့မဟုတ် `POST/GET/DELETE /v1/history`): မူလ ပိတ်ထား၊ memory ထဲမှာပဲ၊ လျှို့ဝှက်ချက် ပုံစံများ မသိမ်းခင် ဖျက်ထား၊ နောက်ဆုံး ၂၀ ခု။ Seed pack အသစ် ၃ ခု (`developer-tools`, `study-focus`, `accessibility-basics`; စုစုပေါင်း ၆ ခု၊ entry ၁၆၃ ခု)။ ရွေးချယ်နိုင်တဲ့ brain-Zepa bridge (`MM_FREEFALL_ZEPA_BIN` + `MM_FREEFALL_ZEPA_PACK`): built-in gate အရင် အမြဲ run ပြီး Zepa က ပိုတင်းကျပ်အောင်ပဲ လုပ်နိုင်တယ်၊ အားနည်းအောင် ဘယ်တော့မှ မလုပ်ပါ။
- **Update check + voice wav စစ်ဆေးမှု (v0.7)** — `update-check` က GitHub latest release ကို မေးပြီး version နှိုင်းကာ asset နာမည် ပြတယ်၊ **ဘာမှ download/install မလုပ်ပါ** (SHA256SUMS နဲ့ ကိုယ်တိုင် စစ်ပါ)။ `/v1/transcribe` က wav header စစ်ပြီး sample rate/channels/ကြာချိန် ပြန်ပြတယ် (16 kHz mono အကောင်းဆုံး)၊ `doctor` က whisper အခြေအနေ ရှင်းရှင်း ပြောတယ်။
- **Continuous screen + private mode (v0.6)**
- **Linux execution + Android နာမည်နဲ့နှိပ်/ရိုက် + TTS (v0.5)**
- **Linux + iOS guide-only + pack registry (v0.4)**

## အမှန်အတိုင်း ကန့်သတ်ချက် (v0.8.0)

- Voice က Android + macOS ပဲ (မြန်မာ ရမရက စက်ပေါ်မူတည်)၊
  Windows က စာရိုက် ဒါမှမဟုတ် whisper-local။
- Screen က တစ်ပုံချင်း attach ပဲ၊ continuous streaming မဟုတ်သေးဘူး။
- Update check က စစ်ရုံပဲ (auto download/install မရှိ)၊ build တွေ unsigned ပါ။

Roadmap အပြည့်အစုံ: [docs/PLAN.md](docs/PLAN.md)

## License

MIT — [LICENSE](LICENSE) ကြည့်ပါ။
