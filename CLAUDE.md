# OnePe POS ERP — project guide for Claude

Multi-tenant POS + inventory system (business types: Restaurant/QSR/Bakery, Retail, Services, Others), a functional and visual
rebuild of **LABAN POS** (https://bakery-pos-490b7.web.app) under the **OnePe** brand.
One Flutter codebase (web, Android, iOS) talking to our own Node/Postgres REST API.

More context: `docs/LOCAL_SETUP.md` (run locally + LAN/IP builds), `docs/SESSION_LOG.md` (what was done and why), `docs/ORIGINAL_APP_REFERENCE.md`
(how the original looks/behaves), `docs/ROADMAP.md` (what's next), `README.md` (setup + API list).

## Ground rules
- **Never reuse LABAN's branding, logo, Firebase keys, or the OCR.space key** embedded in their bundle. Everything is "OnePe".
- The user's **live original app account ("Grand Sallon", a salon) is read-only**. If browsing it with Claude in Chrome: look only — never bill, save, edit or delete. Close own tabs when done.
- Stack decision (made by the user): Flutter + Node/Express + Prisma + PostgreSQL. **Not Firebase.**
- Every product must support a photo (user requirement).

## Layout
```
backend/   Node 22+/26, TypeScript, Express 5, Prisma 6.19, Zod 3, JWT, multer
  prisma/schema.prisma   all models (Shop, Branch, User, Category, Product, ProductBranch, Customer,
                         CustomerPrice, CustomerPayment, Supplier, SupplierPayment, Bill, BillItem,
                         StockBatch, StockMovement, Purchase, PurchaseItem, ReturnNote, ActivityLog,
                         Enquiry, Sequence)
  prisma/seed.ts         super admin + demo bakery
  src/services/          billing (checkout/edit/cancel/restore/delete), stock (FIFO batches),
                         ledger, report, settings, session
  src/routes/            one router per resource; index.ts mounts them under /api
  src/lib/               config, errors, permissions (role matrix), sequence (bill numbers), money, activity
  test/api.test.ts       end-to-end tests (creates & deletes its own shop)
  uploads/               product photos / logos (gitignored), served at /uploads
app/       Flutter 3.41 / Dart 3.11, provider + go_router (assets/brand logos, assets/fonts Manrope)
  lib/core/      api.dart (JSON client, uploadImage, mediaUrl), config.dart (API_URL), theme.dart (AppColors), format.dart
  lib/models/    models.dart (thin typed wrappers over JSON maps)
  lib/state/     session.dart (auth/tenant/branch), catalog.dart, cart.dart (mirrors server totals, offline queue)
  lib/services/  print_service.dart (PDF receipts/KOT/labels/reports, WhatsApp), offline_queue.dart
  lib/ui/widgets/ brand.dart (GradientAppBar, GreenButton, CategoryChip, ProductImage, PhotoPickerBox, RowAction…),
                  app_shell.dart (AppScaffold, AppDrawer, navItems), common.dart (Loader, guard, confirm…)
  lib/ui/screens/ pos/, bills/, inventory/ (hub: products/ + categories + stock/stock_views), customers/, purchases/ (+ suppliers),
                  reports/ (+ dashboard), settings (+ users, branches, offline_data_tiles), admin/
docker-compose.yml  Postgres 16 (user/pass/db: onepe/onepe/onepe_pos, port 5432)
```

## Commands
```bash
docker compose up -d                          # Postgres (Docker Desktop must be running: `open -a Docker`)
cd backend && npm run dev                     # API on :4000 (listens on all interfaces)
cd backend && npm test                        # e2e tests – must stay green (currently 5/5)
cd backend && npx tsc --noEmit -p .           # typecheck
cd backend && npx prisma migrate dev --name <change>   # after editing schema.prisma
cd backend && npm run db:seed                 # idempotent
cd app && flutter analyze                     # must report "No issues found!"
cd app && flutter build web --release --dart-define=API_URL=http://localhost:4000
cd app/build/web && python3 -m http.server 8080 --bind 127.0.0.1   # serve web build
cd app && flutter run -d chrome --dart-define=API_URL=http://localhost:4000
```
Logins (seed): super admin `admin@onepe.local / ChangeMe@123`, shop admin `demo@onepe.local / Demo@1234`,
cashier `cashier@onepe.local / Cashier@123`.

### Offline demo build (no server / DB)
`--dart-define=LOCAL_MODE=true` → every `Api` call is answered inside the app by `app/lib/core/local_backend.dart` (a Dart port of
`backend/src` routes + billing/stock/ledger/report services; same paths and JSON) with all data in one JSON file on the device
(`LocalStore` `onepe_local_db.json`, photos as `local-media/…` → `LocalBackend.mediaBytes`). First start seeds two demo shops; the login
screen's **Demo login** button asks Restaurant or TASMAC and signs in as that shop's admin (cashier logins are typed):
- TASMAC-style liquor outlet (`local_demo_seed.dart`: 35 beer/IMFL/wine items at MRP, GST 0, credit/loyalty off) –
  demo@onepe.local / Demo@1234, cashier@onepe.local / Cashier@123.
- South + North Indian restaurant (`local_demo_restaurant.dart`: 41 dishes/drinks, 5 % GST, tables T1–T8/Family 1–2, KOT, two open
  table orders, only bottled drinks stocked) – restaurant@onepe.local / Demo@1234, captain@onepe.local / Cashier@123. Dish pictures
  `assets/demo_products/rest_*.png` are drawn by `app/tool/make_restaurant_images.py` (names must match the seed).
Each has a week of sample sales. Bump `LocalBackend.seedVersion` when demo data changes. No super admin. Settings → Device & Account → Reset demo data.
**Server rule changes must be mirrored in local_backend.dart.** Test: `cd app && flutter test test/local_backend_test.dart`.
`flutter build apk --release --dart-define=LOCAL_MODE=true` → install with `adb install -r app/build/app/outputs/flutter-apk/app-release.apk`.

### Android
The phone talks to the **API**, never to Postgres directly.
- USB: enable USB debugging → `adb reverse tcp:4000 tcp:4000` → `flutter run --release --dart-define=API_URL=http://localhost:4000`
- Wi-Fi: `flutter build apk --release --dart-define=API_URL=http://<mac-lan-ip>:4000` (Mac IP usually 192.168.0.31 – it was briefly 192.168.29.39 on 2026-10-26; always check `ipconfig getifaddr en0`).
- Emulator: `API_URL=http://10.0.2.2:4000`.
- `usesCleartextTraffic="true"` is set in AndroidManifest for dev HTTP — remove for production (HTTPS).
- Release APK runs on the user's N82 OnePe POS (2026-10-24); iOS not yet built. Release builds keep `isMinifyEnabled = false` (never tested minified).

## Conventions & gotchas
- **Price = item price** (admin sets it in Products); the counter only gives discounts. Entered prices only for variable-price
  products, expense items, ad-hoc lines and offline bills (logged if different). Customer name is optional everywhere.
- Server is authoritative for money: `billing.service.ts` `computeLine/computeTotals`; `app/lib/state/cart.dart` mirrors them for preview only. Change both together.
- Bills use **client-generated UUIDs**; `POST /bills/checkout` is idempotent (offline replay). Offline queue (`services/offline_queue.dart`):
  auto-sync every 30 s / on resume / after login, pending badge, guarded logout, Android backup files in `Download/OnePe/OfflineBills`
  (`OfflineBackup.java`, channel `onepe/backup`; folder granted once via SAF → auto recover + clean-up) re-importable from Settings;
  `/sync/push` marks already-known bills `duplicate`. `Catalog` keeps a per-branch device copy (`LocalStore`) used when offline.
  Backlog uploads only when idle (`UserActivity`); `Api.online` makes offline checkout instant; `CustomerCache` for offline search.
- Photos: server resizes uploads (sharp, ≤1024 px) and serves `<photo>.thumb.webp` (300 px) on demand; `ProductImage` shows the
  thumbnail through the bounded `OfflinePhotos` cache (400 files) – pass `full: true` for the original.
- **Completed bills are issued tax invoices – never edited or deleted** (API returns 409; `editing: true` is rejected). Only **Cancel**
  (admin/manager, reason required → `Bill.cancelReason`, number kept, stock/balances reverted, optional "load items into a new bill");
  **Restore** of a cancelled bill is shop-admin only. Waiting orders (not billed yet) can be continued (normal Proceed/payment flow) or deleted.
- Stock: per-branch `ProductBranch.stock` + FIFO `StockBatch`; bill items store `batchAllocations` so reversals restore exact batches. Every change writes a `StockMovement`. Negative stock is allowed.
- Bill number: `<SHOP INITIALS>-<BRANCH CODE>[-EXP]-<YYYYMMDD>-<SEQ3>` (e.g. `ODB-MAIN-20261015-001`), via `lib/sequence.ts`.
- Menu (`navItems` in app_shell.dart): New Bill, Bills, Inventory, Purchases, Customers, Reports, Settings. Related screens are tabs
  (`HubScaffold` + `HubTab`, `?tab=` in the URL; tabs hidden by permission); a screen's `AppScaffold` inside a hub tab renders
  without its own app bar. Old paths (/products, /stock, /users…) redirect to the matching tab.
- Customer balance > 0 = due, < 0 = **advance**. Bills can be paid from the advance (`Bill.advanceUsed`, method ADVANCE when
  fully covered; server computes it in checkout), change can be kept as advance (`giveChange: false`), advances are
  refunded with `CustomerPayment.isRefund` (counts as money out in reports). Opening balance is set only at creation.
- History: no history tabs – a 🕘 `HistoryButton` at the top of a page opens `showHistory` (`widgets/history_panel.dart`,
  date presets + calendar range, search, PDF); per-page loaders live in `ui/history_sources.dart`.
- **Business type → features**: `backend/src/lib/features.ts` (mirror `app/lib/core/features.dart`, change both): tables, kot, stock,
  batches, barcode, purchases, credit, loyalty, locations – available/default per type, admin switches in `settings.features`.
  Server sends effective `shop.features` and enforces (`requireFeature`, credit/loyalty in billing); the app hides menus, tabs,
  cart actions and form fields via `shop.has('…')`. Settings tabs: Business · Features · Billing & Receipt (whole shop) ·
  Printers · Device & Account (this device) · Users · Branches.
- Permissions: `src/lib/permissions.ts` role matrix; routes use `requirePermission(...)`; Flutter hides menu items via `session.can(...)`.
- Tenant/branch context: `shopIdOf(req)`, `branchIdOf(req)` (header `X-Branch-Id`; super admin uses `X-Shop-Id`).
- Prisma Decimals are serialized to JSON numbers by the replacer in `app.ts`.
- helmet is configured with `crossOriginResourcePolicy: cross-origin` so the Flutter web app can load `/uploads` images.
- `backend/package.json` pins `@types/express-serve-static-core` 5.0.7 (dev dep + override) so `req.params` are `string`.
- `app/pubspec.yaml` has `dependency_overrides: image: 4.9.2` because `pdf 3.12` caps `archive <4.1` (newer `image` breaks web compile).
- Flutter web caches aggressively — when checking a rebuild in Chrome, load `http://127.0.0.1:8080/?v=N#/pos`.
- UI follows the **OnePe brand guide** (Downloads/4. BRAND GUIDELINES): OnePe Blue `#084E8F` + Lime `#D3E278` primary, Navy `#183461`, Amber, Leaf, Cream, Coral secondary;
  **Manrope** only (bundled in `app/assets/fonts`); logos in `app/assets/brand` (`BrandLogo` widget – lime on blue/navy, blue on white; never recolour/redraw).
  Tokens live in `app/lib/core/theme.dart` (`AppColors`); primary action = lime with navy text (`GreenButton`, name kept); blue rounded app bars; lime "step" strip
  under blue panels is the brand element. POS: phone = blue header + floating navy dock with lime cart button; wide (≥900) = navy side rail + cart panel.
  Check phone layouts at 360×640 (5.5").
- Checkout: the cart button is **Print Bill** (no pop-ups, `_pay` in `pos/cart_panel.dart`). Settings → Device & Account → Payments →
  **OnePe payment invocation** (per device; default on for a OnePe POS, off elsewhere): on → a paid sale is saved as `ONEPE`, printed on the
  bill printer, then its PDF is handed to the OnePe app; off → saved as `CASH` and printed only. Credit (cart Credit toggle), advance and
  expense bills are only printed. After Print Bill the cart closes to New Bill; print and OnePe hand-off run in parallel, no progress pop-up, a message only on failure (`runBillAction`, `bill_actions.dart`).
- **OnePe SDK** (repo `~/Downloads/OnePe-Nexgo-Printer-SDK`, `dist/onepe-printer-sdk-1.0.0.aar` → `app/android/app/libs/`): the only way to the POS
  printer and the OnePe payment app. Flutter side `lib/services/onepe_sdk.dart` (vendor file, copied unchanged from the SDK's `docs/flutter/`),
  registered with `flutterEngine.plugins.add(OnePeFlutterPlugin())` in `MainActivity.kt`. `DevicePrinter.printOnePe` → `OnePeSdk.print`,
  `OnePePay.collect` → `OnePeSdk.invokePayment` (needs the OnePe app running, Fast Collect off), `DevicePrinter.isOnePePos` → `getStatus`.
  The AAR bundles the device driver (`com.nexgo.**`) – never add the old `ps-n86` AAR / OnePe printer plugin again (duplicate classes).
  To update: copy the new AAR + `onepe_sdk.dart`, rebuild.
- Printing: per-device `PrinterConfig` (SharedPreferences) with two `PrinterTarget`s – `bill` and `kitchen` (KOT; used only when
  "Same as bill printer" is off). Each: **OnePe POS Printer** (SDK, 2" only; enum value `device`), Bluetooth ESC/POS raster
  (2"/3"/4", bill also A5/A4) or system dialog. Bluetooth native code: `android/app/src/main/java/com/onepe/onepe_pos/`
  (PrinterChannel, PdfRaster, BluetoothEscPos), channel `onepe/printer`.
- Don't add attribution/branding of the original anywhere; don't commit `.env` or `uploads/`.
- Git repo on GitHub; commit/push only when the user asks ("git push").
