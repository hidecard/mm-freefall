# Contributing to Mm Freefall

Thanks for helping. Mm Freefall is a voice + screen agent that can click
and type on a person's device, in English and Burmese. That makes two
things non-negotiable in every contribution: **the safety gate decides**,
and **claims stay honest** — a feature is only described as working when
it is built and tested, and known limits are stated plainly.

Small, focused pull requests are easiest to review. If you are planning
something large, open an issue first so we can agree on the shape before
you spend the effort.

## Ways to contribute

- **Report a bug** — use the bug report template; redact anything
  private (never paste keys, passwords, or screen contents).
- **Request a feature or phrase** — use the feature template. Exact
  English/Burmese wording for new phrases helps a lot.
- **Submit a pack** — instant phrases or per-app notes for the registry.
  See [registry/README.md](registry/README.md) and the pack submission
  template. Packs are data, never code.
- **Fix Burmese or English wording** — plain words are a feature here.
  If a permission or error message is unclear in either language, that
  is a real bug.
- **Test on a real device** — especially macOS/Windows executors, voice
  recognition, and Android accessibility behaviour, which CI cannot
  fully prove. Report the device, OS version, mode, and step log.

## Development setup

Needs Flutter 3.35.7, Go 1.22, and Rust stable.

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test

cd brain/go && go vet ./... && go test ./...
cd core/rust && cargo test
```

Run the pieces locally:

```bash
cd brain/go
go run ./cmd/mm-freefall-brain doctor     # what is missing, in plain words
go run ./cmd/mm-freefall-brain demo --text "အောက်ဆင်း"
go run ./cmd/mm-freefall-brain serve      # 127.0.0.1:8765, localhost only

cd core/rust
cargo run -- demo "scroll down"
```

API keys for the brain come from environment variables only
(`MM_FREEFALL_API_KEY` / `OPENAI_API_KEY` / `OPENROUTER_API_KEY`).
Never commit a key, and never put one in an issue, test, log, or
screenshot.

## Rules that never bend

These are the project's fixed lines. A change that crosses one will be
declined, however useful it looks:

1. **Dry-run is the default.** First launch plans and shows; it clicks
   nothing and sends nothing. Background/Drive require explicit consent.
2. **The safety gate decides every action** — instant, Demo, model, MCP,
   or pack-suggested. Send / delete / pay / submit pause for
   confirmation.
3. **Passwords and secrets are never typed.** A step that needs one
   stops and the user types it themselves.
4. **Nothing can widen its own permission.** A model, a per-app note, or
   a pack cannot disable confirmations or consent. Pack validators
   reject wording that tries.
5. **Unknown command lines are reported, never guessed.**
6. **Privacy by default.** Demo, instant commands, and Dry-run send
   nothing anywhere. Screen frames go to a provider only when the user
   attached one *and* the send-screen toggle is ON (default OFF). The Go
   brain binds localhost by default and never logs request text or keys.
7. **Honest status.** Update the README/docs in the same change when
   behaviour changes, including the honest-limits list. Do not claim
   real-device verification that did not happen.

## Consistency across surfaces

The instant-command grammar, safety rules, and command protocol exist in
Dart, Go, Rust, and the Zepa packs — deliberately, so each surface is
tested against the same rules. If you change a rule or add a phrase,
change it everywhere it lives and add tests on each surface. The PR
template has a checklist for this.

User-facing text ships in **English and Burmese**. If you can only write
one, say so in the PR and someone can help with the other — do not ship
machine-guessed Burmese silently.

UI changes should be checked at phone and desktop widths, in light and
dark (dark follows the system; there is no in-app toggle to add).
Material icons, not emoji icons.

## Pull requests

- One topic per PR; describe what changed, why, and how you verified it.
- Tick only the checks you actually ran. "Not run, because …" is a
  perfectly good answer; a false green box is not.
- Screenshots for UI changes: real screens, phone and desktop, nothing
  private visible.
- Security fixes: follow [SECURITY.md](SECURITY.md) first — do not open
  a public PR describing an exploitable gate bypass before it is fixed.

## Code of conduct

Be kind and concrete; see [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

---

# မြန်မာဘာသာ

## Mm Freefall မှာ ပါဝင်ကူညီရန်

ကူညီပေးတဲ့အတွက် ကျေးဇူးတင်ပါတယ်။ Mm Freefall ဆိုတာ အင်္ဂလိပ် + မြန်မာ
နှစ်ဘာသာနဲ့ အလုပ်လုပ်တဲ့ voice + screen agent ဖြစ်ပြီး လူတစ်ယောက်ရဲ့
device ပေါ်မှာ click လုပ်တာ၊ စာရိုက်တာတွေ လုပ်ပေးနိုင်ပါတယ်။ ဒါကြောင့်
ပါဝင်မှုတိုင်းမှာ မဖြစ်မနေ လိုက်နာရမယ့် အချက် နှစ်ချက် ရှိပါတယ် —
**safety gate က ဆုံးဖြတ်ရမယ်**၊ ပြီးတော့ **ပြောဆိုချက်တွေ ရိုးသားရမယ်**
(ဆောက်ပြီး စမ်းသပ်ပြီးမှသာ "အလုပ်လုပ်တယ်" လို့ ပြောရပြီး သိထားတဲ့
ကန့်သတ်ချက်တွေကို ပွင့်ပွင့်လင်းလင်း ဖော်ပြရပါမယ်)။

PR ငယ်ငယ်၊ အကြောင်းအရာ တစ်ခုတည်းကို အာရုံစိုက်ထားတာက review လုပ်ရ
အလွယ်ဆုံးပါ။ အကြီးစား အပြောင်းအလဲ စီစဉ်ထားရင် အားစိုက်မှု မကုန်ခင်
issue အရင် ဖွင့်ပြီး ပုံစံကို သဘောတူညီချက် ယူပါ။

### ပါဝင်နိုင်တဲ့ နည်းလမ်းများ

- **Bug တင်ပြရန်** — bug report template ကို သုံးပါ။ ကိုယ်ရေးကိုယ်တာ
  အချက်အလက်တွေ ဖယ်ရှားပါ (key၊ စကားဝှက်၊ screen အကြောင်းအရာတွေ
  လုံးဝ မထည့်ပါနဲ့)။
- **Feature သို့မဟုတ် စကားစု တောင်းဆိုရန်** — feature template ကို
  သုံးပါ။ စကားစုအသစ်အတွက် အင်္ဂလိပ်/မြန်မာ စာသား အတိအကျ ပေးရင်
  အများကြီး အထောက်အကူ ဖြစ်ပါတယ်။
- **Pack တင်သွင်းရန်** — registry အတွက် instant စကားစုများ သို့မဟုတ်
  app အလိုက် မှတ်စုများ။ [registry/README.md](registry/README.md) နဲ့
  pack submission template ကို ကြည့်ပါ။ Pack ဆိုတာ data သာဖြစ်ပြီး
  code မဟုတ်ပါ။
- **မြန်မာ/အင်္ဂလိပ် စာသား ပြင်ရန်** — ရှင်းလင်းတဲ့ စကားလုံးတွေက ဒီ
  project ရဲ့ feature တစ်ခုပါ။ Permission သို့မဟုတ် error message
  တစ်ခု ဘာသာတစ်ခုခုမှာ မရှင်းရင် အဲဒါ bug အစစ်ပါ။
- **Device အစစ်မှာ စမ်းသပ်ရန်** — အထူးသဖြင့် macOS/Windows executor၊
  အသံမှတ်သားမှု၊ Android accessibility အပြုအမူတွေက CI နဲ့ အပြည့်အဝ
  သက်သေပြလို့ မရပါ။ Device၊ OS version၊ mode၊ step log တို့ကို
  တင်ပြပေးပါ။

### Development setup

Flutter 3.35.7၊ Go 1.22၊ Rust stable လိုအပ်ပါတယ်။

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test

cd brain/go && go vet ./... && go test ./...
cd core/rust && cargo test
```

Brain အတွက် API key တွေက environment variable ကနေသာ လာရပါမယ်
(`MM_FREEFALL_API_KEY` / `OPENAI_API_KEY` / `OPENROUTER_API_KEY`)။
Key ကို commit မလုပ်ပါနဲ့၊ issue/test/log/screenshot ထဲမှာလည်း
မထည့်ပါနဲ့။

### ဘယ်တော့မှ မချိုးဖောက်ရမယ့် စည်းမျဉ်းများ

1. **Dry-run က default ဖြစ်ရမယ်။** ပထမဆုံး ဖွင့်ချိန်မှာ plan ပြရုံသာ
   ဖြစ်ပြီး ဘာမှ click မလုပ်၊ ဘာမှ မပို့ပါ။ Background/Drive အတွက်
   ရှင်းလင်းတဲ့ consent လိုအပ်ပါတယ်။
2. **Action တိုင်းကို safety gate က ဆုံးဖြတ်ရမယ်** — instant၊ Demo၊
   model၊ MCP၊ pack က အကြံပြုတာ အားလုံး ပါဝင်ပါတယ်။
   ပို့/ဖျက်/ငွေချေ/တင်သွင်း အဆင့်တွေက အတည်ပြုချက်အတွက် ရပ်ရပါမယ်။
3. **စကားဝှက်နဲ့ လျှို့ဝှက်ချက်တွေကို ဘယ်တော့မှ မရိုက်ပါ။** လိုအပ်တဲ့
   အဆင့်ရောက်ရင် ရပ်ပြီး user ကိုယ်တိုင် ရိုက်ရပါမယ်။
4. **ဘယ်အရာမှ ကိုယ့်ခွင့်ပြုချက်ကို ကိုယ်တိုင် မချဲ့ရပါ။** Model၊ app
   မှတ်စု၊ pack တစ်ခုမှ အတည်ပြုချက် သို့မဟုတ် consent ကို ပိတ်လို့
   မရပါ။
5. **မသိတဲ့ command စာကြောင်းတွေကို ခန့်မှန်းမလုပ်ဘဲ တင်ပြရမယ်။**
6. **Privacy က default ဖြစ်ရမယ်။** Demo၊ instant command၊ Dry-run
   တွေက ဘယ်ကိုမှ ဘာမှ မပို့ပါ။ Screen frame က user က attach လုပ်ပြီး
   send-screen toggle ဖွင့်ထားမှသာ (default ပိတ်ထားပါတယ်) provider
   ဆီ သွားပါတယ်။ Go brain က localhost မှာသာ နားထောင်ပြီး request
   စာသား သို့မဟုတ် key တွေကို log မလုပ်ပါ။
7. **အခြေအနေ ရိုးသားရမယ်။** အပြုအမူ ပြောင်းရင် README/docs ကို
   အပြောင်းအလဲ တစ်ခုတည်းမှာ update လုပ်ပါ၊ honest-limits စာရင်း
   အပါအဝင်ပါ။ မလုပ်ခဲ့တဲ့ real-device စမ်းသပ်မှုကို လုပ်ခဲ့တယ်လို့
   မပြောပါနဲ့။

### Surface အားလုံး ကိုက်ညီမှု

Instant-command grammar၊ safety စည်းမျဉ်း၊ command protocol တွေက
Dart၊ Go၊ Rust၊ Zepa pack တွေမှာ ရှိပါတယ် — surface တိုင်းကို
စည်းမျဉ်း အတူတူနဲ့ စမ်းသပ်နိုင်အောင် တမင် လုပ်ထားတာပါ။ စည်းမျဉ်း
ပြောင်းရင် သို့မဟုတ် စကားစု ထည့်ရင် ရှိတဲ့ နေရာတိုင်းမှာ ပြောင်းပြီး
surface တိုင်းမှာ test ထည့်ပါ။

User မြင်ရတဲ့ စာသားတွေက **အင်္ဂလိပ် + မြန်မာ** နှစ်ဘာသာ ပါရပါမယ်။
တစ်ဘာသာတည်းသာ ရေးနိုင်ရင် PR မှာ ပြောပါ — တစ်ယောက်ယောက် ကူညီနိုင်ပါတယ်။
ခန့်မှန်းထားတဲ့ မြန်မာစာကို တိတ်တိတ် မတင်ပါနဲ့။

### Pull request များ

- PR တစ်ခုမှာ အကြောင်းအရာ တစ်ခုတည်းသာ ထားပါ။ ဘာပြောင်းတယ်၊ ဘာကြောင့်၊
  ဘယ်လို စမ်းသပ်ခဲ့တယ်ဆိုတာ ဖော်ပြပါ။
- တကယ် run ခဲ့တဲ့ check တွေကိုသာ tick လုပ်ပါ။ "မ run ခဲ့ပါ၊ အကြောင်းက
  …" ဆိုတာ လက်ခံနိုင်တဲ့ အဖြေပါ။
- UI အပြောင်းအလဲအတွက် screenshot: screen အစစ်၊ phone + desktop၊
  ကိုယ်ရေးကိုယ်တာ ဘာမှ မမြင်ရစေပါနဲ့။
- Security ပြင်ဆင်ချက်များ: [SECURITY.md](SECURITY.md) ကို အရင်
  လိုက်နာပါ။

အပြုအမူ စည်းကမ်းအတွက် [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md) ကို
ကြည့်ပါ။
