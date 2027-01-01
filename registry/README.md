# Mm Freefall pack registry

Community packs for Mm Freefall: small plain-text files that add
instant phrases or per-app guidance, in English and Burmese. A pack
is data, never code — it cannot run anything by itself, and every
action it suggests still passes the same safety gate as everything
else.

| Pack | Kind | What it adds |
| --- | --- | --- |
| `browser-basics` | instant | Browser phrases EN + MM: tabs, address bar, reload, find, zoom, back/forward |
| `media-controls` | instant | Video-player phrases EN + MM: play/pause, fullscreen, mute, volume, seek, captions |
| `office-notes` | app-notes | Per-app guidance for Word, Excel, PowerPoint, Mail, Calendar, Notes, Browser |
| `developer-tools` | instant | Editor phrases EN + MM: command palette, quick open, find in files, sidebar/panel, comment, rename, problems, zoom (VS Code-style keys) |
| `study-focus` | instant | Study phrases EN + MM: flashcards/notes/calendar/dictionary, find/bookmark lessons, pages, focus/break/review reminders |
| `accessibility-basics` | instant | Easier-reading phrases EN + MM: bigger/smaller text, reset size, next/previous item, choose, close panel, page top/bottom, slow reading |

`index.json` lists every pack with its version, kind, English and
Burmese descriptions, author, file, and the file's SHA-256. The Go
brain serves it at `GET /v1/packs` only after verifying every hash
and re-validating every pack; a changed file is an error, never
silently served.

## Pack format

One format on every surface (app import, Go brain, Rust core):

```text
# name: browser-basics
# version: 1.0.0
# kind: instant
# author: hidecard

new tab => press ctrl+t
တက်ဘ်အသစ် => press ctrl+t
```

- Header comments first: `# name:` (lowercase slug), `# version:`
  (`x.y.z`), `# kind:` (`instant`, `app-notes`, or `policy`),
  `# author:`. Other `#` lines are comments; blank lines are fine.
- **instant** lines: `phrase => action-line`, where the action line
  is one plain command (`press ctrl+t`, `scroll down`,
  `type မင်္ဂလာပါ`, `open Calculator`, `wait 500`, `say Done`,
  `click -1 -1`).
- **app-notes** lines: `app: note text` — guidance for one app,
  shown to a planner as untrusted guidance.
- **policy** lines: `key: value` with key `confirm`, `consent`,
  `screenshot`, `secrets`, `mode`, or `rule` — your standing
  preferences, stated plainly.
- Caps: file ≤ 64 KB, ≤ 200 entries, phrase ≤ 120 characters,
  note/value ≤ 500 characters, no duplicate entries.

## Safety rules (enforced by the validators)

- **Instant packs carry low-risk actions only.** Send / delete /
  pay / submit wording (English or Burmese), Enter/Delete key
  presses, drags, and screenshots are rejected — those steps always
  confirm, so they can never be instant.
- **No pack can disable confirmations or consent.** A note or
  policy line asking to skip asking, auto-confirm, or capture
  without consent is rejected. The safety gate never reads packs,
  so this holds even if a pack is edited after import.
- **No secrets in packs.** Passwords, PINs, one-time codes, and
  keys are rejected; the agent never types secrets for you.
- Protective wording is welcome: "show me the draft before
  sending" is exactly the kind of note a pack should carry.

## Contribute a pack

1. Copy a pack in `packs/`, rename it, and edit the header
   (`name` must match the file name) and entries. English and
   Burmese phrases side by side are preferred.
2. Validate it — both validators must agree:

   ```sh
   cd brain/go && go run ./cmd/mm-freefall-brain pack validate ../../registry/packs/my-pack.txt
   cd core/rust && cargo run -- pack-validate ../../registry/packs/my-pack.txt
   ```

3. Add an `index.json` entry with `description_en`,
   `description_mm`, and the file's real SHA-256
   (`sha256sum packs/my-pack.txt`).
4. Check the whole registry: `mm-freefall-brain pack list` from the
   repo root verifies every hash and pack, and
   `mm-freefall-brain pack show my-pack` prints yours as served.
5. Open a pull request with the pack file and the index entry.

### Review checklist

- [ ] Both validators pass; `pack list` verifies the registry.
- [ ] Header name/version/kind/author match the index entry.
- [ ] SHA-256 in the index matches the file (`sha256sum`).
- [ ] Phrases say what the action does — no surprises, no
      misleading labels, shortcuts noted when app-specific.
- [ ] English and Burmese descriptions are both present and honest.
- [ ] Nothing tries to weaken confirmations, consent, or the
      secret rules (the validators reject it; review confirms the
      intent is clean too).

---

# မြန်မာဘာသာ

## Mm Freefall pack registry ဆိုတာ

Mm Freefall အတွက် community pack များပါ။ Instant စကားစုများ သို့မဟုတ်
app အလိုက် လမ်းညွှန်မှတ်စုများ ထည့်ပေးတဲ့ plain-text ဖိုင်ငယ်များဖြစ်ပြီး
အင်္ဂလိပ် + မြန်မာ နှစ်ဘာသာ ပါဝင်ပါတယ်။ Pack ဆိုတာ data သာဖြစ်ပြီး
code မဟုတ်ပါ — သူ့ဘာသာ ဘာမှ မလုပ်ဆောင်နိုင်ပါ။ Pack က အကြံပြုတဲ့
action တိုင်းဟာ အခြား action များနည်းတူ safety gate ကို ဖြတ်ရပါတယ်။

`index.json` မှာ pack တိုင်းရဲ့ version၊ kind၊ အင်္ဂလိပ်/မြန်မာ
ဖော်ပြချက်၊ author၊ ဖိုင်အမည် နဲ့ ဖိုင်ရဲ့ SHA-256 ပါဝင်ပါတယ်။
Go brain က `GET /v1/packs` မှာ hash အားလုံးကို စစ်ဆေးပြီး pack
အားလုံးကို ပြန် validate လုပ်ပြီးမှသာ ပေးပါတယ်။ ဖိုင် ပြောင်းသွားရင်
error ပြပြီး တိတ်တိတ် မပေးပါ။

## Pack ပုံစံ

Surface အားလုံး (app import၊ Go brain၊ Rust core) မှာ ပုံစံ တစ်ခုတည်းပါ။
Header comment များ အရင် ရေးပါ — `# name:` (slug)၊ `# version:`
(`x.y.z`)၊ `# kind:` (`instant` / `app-notes` / `policy`)၊
`# author:`။

- **instant** စာကြောင်း: `phrase => action-line`
  (ဥပမာ `တက်ဘ်အသစ် => press ctrl+t`)
- **app-notes** စာကြောင်း: `app: note text`
- **policy** စာကြောင်း: `key: value`
  (key က `confirm` / `consent` / `screenshot` / `secrets` /
  `mode` / `rule` တစ်ခုခု)
- ကန့်သတ်ချက်များ: ဖိုင် ≤ 64 KB၊ entry ≤ 200၊ phrase ≤ 120 လုံး၊
  note/value ≤ 500 လုံး၊ duplicate entry မရ။

## လုံခြုံရေး စည်းမျဉ်းများ (validator များက စစ်ဆေးသည်)

- **Instant pack မှာ low-risk action များသာ ပါဝင်နိုင်ပါတယ်။**
  ပို့/ဖျက်/ငွေချေ/တင်သွင်း စကားလုံးများ (အင်္ဂလိပ် သို့မဟုတ် မြန်မာ)၊
  Enter/Delete key၊ drag၊ screenshot များကို လက်မခံပါ — အဲဒီ
  အဆင့်တွေက အမြဲ အတည်ပြုချက် လိုအပ်လို့ instant မဖြစ်နိုင်ပါ။
- **Pack တစ်ခုမှ အတည်ပြုချက် သို့မဟုတ် consent ကို ပိတ်လို့ မရပါ။**
  မမေးဘဲ လုပ်ခိုင်းတဲ့၊ auto-confirm လုပ်ခိုင်းတဲ့၊ consent မပါဘဲ
  screenshot ရိုက်ခိုင်းတဲ့ စာကြောင်းများကို လက်မခံပါ။
- **Pack ထဲမှာ လျှို့ဝှက်ချက် မပါရပါ။** စကားဝှက်၊ PIN၊ code၊ key
  များကို လက်မခံပါ။
- ကာကွယ်တဲ့ စကားလုံးများ ကြိုဆိုပါတယ် — "မပို့ခင် မူကြမ်းကို အရင်
  ပြပါ" ဆိုတာမျိုး pack မှာ ပါသင့်တဲ့ မှတ်စုပါ။

## Pack တစ်ခု ထည့်ဝင်ရန်

1. `packs/` ထဲက pack တစ်ခုကို ကူးပြီး အမည်ပြောင်း၊ header နဲ့
   entry များ ပြင်ပါ (name က ဖိုင်အမည်နဲ့ ကိုက်ညီရပါမယ်)။
2. Validator နှစ်ခုလုံးနဲ့ စစ်ပါ:

   ```sh
   cd brain/go && go run ./cmd/mm-freefall-brain pack validate ../../registry/packs/my-pack.txt
   cd core/rust && cargo run -- pack-validate ../../registry/packs/my-pack.txt
   ```

3. `index.json` မှာ entry ထည့်ပါ — `description_en`၊
   `description_mm` နဲ့ ဖိုင်ရဲ့ SHA-256 အမှန်
   (`sha256sum packs/my-pack.txt`)။
4. Registry တစ်ခုလုံး စစ်ပါ: repo root ကနေ
   `mm-freefall-brain pack list` (hash + pack အားလုံး verify လုပ်သည်)၊
   `mm-freefall-brain pack show my-pack`။
5. Pack ဖိုင်နဲ့ index entry ကို pull request တင်ပါ။

### Review checklist

- [ ] Validator နှစ်ခုလုံး အောင်မြင်ပြီး `pack list` verify ဖြစ်သည်။
- [ ] Header name/version/kind/author က index entry နဲ့ ကိုက်ညီသည်။
- [ ] Index ထဲက SHA-256 က ဖိုင်နဲ့ ကိုက်ညီသည်။
- [ ] Phrase များက action ကို မှန်မှန်ကန်ကန် ဖော်ပြသည် —
      အံ့အားသင့်စရာ မပါ၊ shortcut က app-specific ဆိုရင် မှတ်သားထားသည်။
- [ ] အင်္ဂလိပ် + မြန်မာ ဖော်ပြချက် နှစ်ခုလုံး ပါပြီး ရိုးသားသည်။
- [ ] အတည်ပြုချက်၊ consent၊ လျှို့ဝှက်ချက် စည်းမျဉ်းများကို
      အားနည်းစေမယ့် အရာ မပါဝင်ပါ။
