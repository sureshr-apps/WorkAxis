# WorkAxis Architecture Documentation

This document records the current architectural foundation and engineering decisions for the Flutter application. It complements the constraints in `AGENTS.md` and must reflect the codebase as it actually exists.

## 1. Application Model

WorkAxis is **one Flutter application** with role-based navigation and permissions.

Primary targets:

- Android smartphones
- Android tablets
- Web browsers

Initial roles:

- Platform Owner
- Platform Administrator
- Organization Admin
- Branch Manager
- Employee

Platform-level and customer-level experiences live in the same Flutter codebase. Separate admin and customer applications must not be introduced unless the product direction changes explicitly.

Customer-side users (`Organization Admin`, `Branch Manager`, and `Employee`) belong to exactly **one customer organization**. They do not select or switch between customer organizations.

`Platform Owner` and `Platform Administrator` are platform-level users. They may manage multiple customer organizations through platform administration, but they do not switch customer-organization membership contexts.

A `Branch Manager` may be assigned to multiple branches inside their organization. When more than one active branch is assigned, the manager must select a branch before entering branch-scoped operational screens. The selected branch becomes the active branch context until changed.

## 2. Project Organization

WorkAxis follows a **feature-first, clean, pragmatic architecture**:

```text
lib/
├── app/
│   ├── app.dart                   # Root application widget
│   ├── bootstrap/                 # Application startup and dependency registration
│   ├── routing/                   # Centralized GoRouter configuration, guards and role destinations
│   ├── session/                   # SessionController: sign-out and per-session state lifecycle
│   ├── startup/                   # Splash shown while a previous session is restored
│   ├── shell/                     # Adaptive authenticated application shells
│   └── theme/                     # Material 3 theme and shared visual tokens
│
├── core/
│   ├── constants/                 # Breakpoints and genuinely shared constants
│   ├── errors/                    # Typed application failures, backend error mapper, user-safe messages
│   ├── formatting/                # Cached date/time/number formatters (AppFormatters)
│   ├── session/                   # SessionScoped contract implemented by controllers
│   ├── state/                     # RequestGeneration (stale-response guard), SafeNotifier
│   ├── time/                      # Injectable clock (Now / Clock)
│   ├── responsive/                # Adaptive layout helpers and breakpoints
│   ├── services/                  # Cross-cutting services
│   ├── utils/                     # Focused validators / formatters
│   └── widgets/                   # Genuinely reusable application widgets
│
├── features/
│   ├── authentication/
│   ├── access/
│   ├── platform/
│   ├── branches/
│   ├── employees/
│   ├── attendance/
│   ├── returns/
│   ├── reports/
│   ├── notifications/
│   └── profile/
│
└── main.dart                      # Flutter entry point
```

This is a guideline, not a requirement to create empty folders. Feature-specific code stays inside its feature until genuine cross-feature reuse exists.

## 3. State Management Strategy

The project uses a **single pragmatic state-management approach**:

- `Provider` for dependency / state exposure.
- `ChangeNotifier` and `ValueNotifier` for controllers and state where appropriate.
- UI state, feature/application state, business rules, and data access remain separate responsibilities.
- Widgets must not directly query Firebase, PostgreSQL, Firestore, or mock collections.

If the implementation later proves this approach insufficient, any replacement must be treated as an architectural change and documented before introducing a competing state-management pattern.

## 4. Mock-First Data Architecture

The first implementation phase uses **mock data**, but the architecture is production-oriented from the beginning.

Presentation and state-management code call stable repository/service functions. They never consume mock literals directly.

Conceptual flow during UI development:

```text
Presentation
    ↓
Controller / State
    ↓
Repository contract
    ↓
Mock data source
```

Later backend integration:

```text
Presentation
    ↓
Same Controller / State
    ↓
Same Repository contract
    ↓
Real Firebase / PostgreSQL / Firestore data source
```

The goal is to preserve, wherever practical:

- Function names
- Function signatures
- Return models
- State/controller calling code
- Presentation code

Only the underlying repository/data-source implementation should change when real backend integration begins.

### Implemented Repository Contracts

WorkAxis defines stable domain repository contracts in `lib/features/*/domain/repositories/`:

- `AuthenticationRepository`:
  - `Future<AuthenticationResult> signIn({required String identifier, required String password})`
  - `Future<void> signOut()`
  - `Future<void> changePassword({required String currentPassword, required String newPassword})`
  - `Future<AppUser?> getCurrentUser()` and `Stream<AppUser?> authStateChanges()`
- `AccessRepository`:
  - `Future<UserAccessContext> resolveCurrentUserAccess(AppUser user)`
  - `Future<List<BranchSummary>> getAssignedBranches(String userId)`
  - `Future<bool> validateBranchAccess({required String userId, required String branchId})`
- `PlatformDashboardRepository`:
  - `Future<PlatformDashboardSummary> getPlatformDashboardSummary()`
  - `Future<List<RecentOrganizationSummary>> getRecentOrganizations({int limit})`
- `OrganizationDashboardRepository`:
  - `Future<OrganizationDashboardSummary> getOrganizationDashboardSummary(String orgId)`
  - `Future<AttendanceSummary> getOrganizationAttendanceSummary(String orgId)`
  - `Future<List<AttentionItem>> getOrganizationAttentionItems(String orgId)`
- `BranchDashboardRepository`:
  - `Future<BranchDashboardSummary> getBranchDashboardSummary(String branchId)`
  - `Future<AttendanceSummary> getBranchAttendanceSummary(String branchId)`
  - `Future<List<AttentionItem>> getBranchAttentionItems(String branchId)`
- `EmployeeHomeRepository`:
  - `Future<EmployeeHomeSummary> getEmployeeHomeSummary()`
  - `Future<EmployeeHomeSummary> recordAttendanceAction(AttendanceAction action)`
- `BranchManagementRepository`:
  - organization-scoped branch listing, lookup, and save operations
  - branch manager choices, kiosk pairing token generation, and mock pairing completion
- `OrganizationMembersRepository`:
  - account listing and lookup scoped by organization, active branch, and current role
  - account profile save with an initial password passed transiently to the repository
- `AttendanceRepository`:
  - date-scoped attendance listing for an organization, active branch, or employee
  - exception verification and dismissal with role and branch checks
- `AttendanceExceptionsRepository` (provided app-wide; screens build their own
  controllers from it):
  - an employee's sessions with a missing or late check-out, and check-out
    correction requests (`RequestCheckoutCorrection`)
  - pending corrections for an organization or active branch, and their
    approval (`ReviewCheckoutCorrection`); overtime is no longer decided here
    (see section 26)
  - reads come from Firestore (scoped to satisfy the rules); every decision goes
    through `dataOp`, which updates the attendance entry server-side

Attendance sessions are dated by their shift: a night shift belongs to the day
it started even when it is checked out after midnight. Scheduled shift end,
actual check-out and session expiry are separate; `CheckoutStage`
(`checkout_stage.dart`) derives the in-app reminder and overdue state from the
deadlines the server stores on each entry. See "Shift sessions, overtime and
check-out corrections" in `docs/backend-api.md`.

### Mock Isolation

Mock implementations live exclusively under `lib/features/*/data/`:
- `MockAuthDataSource` and `MockAuthRepository`: Provide realistic latency, user records with alias resolution (`username`, `email`, `phone`), and authentication failure modes.
- `MockAccessDataSource` and `MockAccessRepository`: Provide realistic role and branch mappings (e.g. single-branch vs multi-branch assignments, organization metadata).
- `MockPlatformDashboardDataSource` and `MockPlatformDashboardRepository`: Provide realistic platform overview metrics (Total Organizations, Active Organizations, Suspended Organizations, Platform Administrators) and recent customer organization onboarding items.
- `MockPlatformUsersDataSource` and `MockPlatformUsersRepository`: Provide fictional Platform Administrator profiles for owner-managed search, profile updates, and reversible access suspension. Initial passwords remain transient and are never stored in mock profile data.
- `MockOrganizationDashboardDataSource` and `MockOrganizationDashboardRepository`: Provide organization-wide KPIs, today's attendance breakdown, and prioritized attention items.
- `MockBranchDashboardDataSource` and `MockBranchDashboardRepository`: Provide branch-isolated operational KPIs, attendance rates, and localized attention items.
- `MockEmployeeHomeDataSource` and `MockEmployeeHomeRepository`: Provide action-oriented attendance actions (Check In, Start Break, End Break, Check Out), shift progress, geofence status, and pending returns.
- `MockBranchManagementRepository`: Uses `MockAccessDataSource` as the authoritative branch and user-to-branch assignment source; keeps geofence and kiosk state in branch-specific mock settings. Pairing codes are generated in memory and not persisted.
- `MockOrganizationMembersRepository`: Stores typed organization member fixtures, enforces role and branch scopes, and updates the access projection after mock profile changes. The initial password is discarded; newly created mock profiles do not authenticate until a future auth integration wires them to Firebase Authentication.
- `MockAttendanceRepository`: Stores typed daily/history fixtures, scopes employee reads to the current employee and manager reads to the active assigned branch, and supports mock exception review.
- `MockAttendanceExceptionsRepository`: In-memory check-out corrections (a night shift with a missing check-out, a pending correction and a session with unpaid extra time) with the same role and branch scoping.
- `MockOvertimeRepository`: In-memory overtime requests (an offer waiting for the employee, a request waiting for a manager, an accepted and a declined window) applying the server rules the screens depend on (future start, no overlap, the other side answers, nothing changes once a window starts).

Controllers interact strictly with the abstract repository interfaces injected via `Provider`. Replacing mock data with real Firebase / PostgreSQL (through the `dataOp` data gateway) data sources requires zero modifications to presentation widgets or controllers.

Mock data must:

- Use the same typed models expected by real implementations.
- Support realistic loading, empty, success, and failure states where useful.
- Stay outside widgets.
- Be replaceable without rewriting presentation code.

## 5. Authentication Architecture

Authentication uses an identifier plus password.

A user may sign in using any identifier attached to the same account:

- Chosen username
- Email address, when provided
- Phone number, when provided

All available identifiers use the same account password.

The application does **not** use:

- OTP login
- Google sign-in
- Public registration
- Email-based password recovery
- Self-service forgotten-password recovery

Accounts are created only by authorized administrators. The creating administrator sets the initial password. Authorized administrators may reset forgotten passwords. Users may voluntarily change their own password after signing in. Administrator-set or reset passwords do not require a forced change on next login.

Passwords must never be stored in PostgreSQL, Firestore, local mock data intended to mirror production records, logs, or presentation models. Production password handling remains the responsibility of Firebase Authentication / trusted authentication services.

The presentation layer calls a stable contract such as:

```text
signIn(identifier, password)
```

The future production implementation may internally resolve the supplied username/email/phone alias before completing Firebase Authentication. That implementation detail must not leak into the UI.

## 6. Account Creation Permissions

Current account-creation boundaries:

- `Platform Owner` may create and manage `Platform Administrator` accounts.
- `Organization Admin` may create other `Organization Admin`, `Branch Manager`, and `Employee` accounts inside their organization.
- `Branch Manager` may create `Employee` accounts only for branches they are authorized to manage.
- `Employee` cannot create login accounts.

Account-creation permissions do not automatically imply password-reset or broader user-administration permissions unless those rights are explicitly defined.

## 7. Access Context

After authentication, the application resolves a typed access context rather than making role decisions independently inside individual screens.

The context may include:

```text
Authenticated user
Account status
Role
Organization context (customer-side roles)
Assigned branch IDs (Branch Manager)
Active branch ID (when branch-scoped)
Permissions
```

For customer users, organization context is fixed to their single organization.

### Active Branch Context Management

Branch context is managed via `BranchContextController`:
- Stored as an immutable `ActiveBranchContext` instance holding `branchId`, `branchName`, `branchCode`, and `organizationId`.
- Set only from verified assigned branches via `selectBranch(BranchSummary)`.
- Validated to ensure Branch Managers can never select a branch outside their authorized assignment set.
- Cleared upon sign-out or when explicitly changing active branches.
- Branch-scoped dashboards automatically refresh their data when the active branch context changes.

## 8. Routing, Navigation Shells & Guards

Centralized routing uses **GoRouter** with role-based `ShellRoute` compositions in `lib/app/routing/app_router.dart`:

```text
/sign-in               -> SignInScreen
/access-verification   -> AccessVerificationScreen
/select-branch         -> BranchSelectionScreen

// Platform Shell
/platform                        -> PlatformHomeScreen
/platform/organizations          -> OrganizationsListScreen
/platform/organizations/add      -> AddOrganizationScreen
/platform/organizations/:id      -> OrganizationDetailsScreen
/platform/organizations/:id/edit -> EditOrganizationScreen
/platform/users                  -> PlatformUsersListScreen (Platform Owner only)
/platform/users/add              -> PlatformAdministratorFormScreen
/platform/users/:id              -> PlatformAdministratorDetailsScreen
/platform/users/:id/edit         -> PlatformAdministratorFormScreen

// Organization Admin Shell
/organization                    -> OrganizationHomeScreen
/organization/branches           -> BranchManagementScreen
/organization/employees          -> EmployeeDirectoryScreen
/organization/attendance         -> AttendanceOperationsScreen
/organization/returns            -> FeaturePlaceholderScreen
/organization/leaves             -> LeavesScreen (role-scoped applications and review)
/organization/reports            -> FeaturePlaceholderScreen
/organization/settings           -> FeaturePlaceholderScreen

// Branch Manager Shell
/branch-manager                  -> BranchHomeScreen
/branch-manager/employees        -> EmployeeDirectoryScreen (active branch only)
/branch-manager/attendance       -> AttendanceOperationsScreen (active branch only)
/branch-manager/returns          -> FeaturePlaceholderScreen
/branch-manager/leaves           -> LeavesScreen (own applications and active-branch employee queue)
/branch-manager/reports          -> FeaturePlaceholderScreen

// Employee Shell
/employee                        -> EmployeeHomeScreen
/employee/attendance             -> AttendanceOperationsScreen (self only)
/employee/returns                -> FeaturePlaceholderScreen
/employee/leaves                 -> LeavesScreen (own applications)
/employee/profile                -> FeaturePlaceholderScreen
```

### AdaptiveAppShell

The authenticated application shell dynamically adapts based on screen width:
- **Compact (`<600dp`)**: Collapsible navigation side pane (drawer) opened via hamburger menu button in the app bar, with role-specific items.
- **Medium (`600–839dp`)**: Collapsible navigation side pane (drawer) opened via hamburger menu button in the app bar.
- **Expanded (`≥840dp`)**: Persistent navigation sidebar with organization branding, role chip, item list with active indicators, active branch context banner (for Branch Manager), top console header bar, and user profile menu.

The router includes a centralized redirect guard reacting to `AuthController`, `AccessController`, and `BranchContextController`:
1. Unauthenticated users are redirected to `/sign-in`.
2. Authenticated users without resolved access are redirected to `/access-verification`.
3. Branch Managers without an active branch context are always gated (`/no-branch-assigned` when no active branch is assigned, otherwise `/select-branch`). See section 17.
4. Users attempting to access a route for a different role are redirected to their permitted workspace.

Conceptual routing flow:

```text
Sign In
  ↓
Verify / Resolve Access
  ↓
Role Resolution
  ├── Platform Owner → Platform shell (/platform)
  ├── Platform Administrator → Platform shell (/platform)
  ├── Organization Admin → Organization Admin shell (/org-admin)
  ├── Branch Manager
  │      ├── one active assigned branch → Branch Manager shell (/branch-manager)
  │      └── multiple active assigned branches → Branch Selection (/select-branch) → Branch Manager shell (/branch-manager)
  └── Employee → Employee shell (/employee)
```

Protected routes must not depend solely on hidden navigation items. Guards and backend authorization must enforce access boundaries.

No customer organization-selection or organization-switching route should exist for Organization Admins, Branch Managers, or Employees.

## 9. Backend Direction

The production backend uses the Firebase ecosystem with a **hybrid persistence strategy**.

Planned services:

- **Firebase Authentication** — authenticated identity and password handling.
- **PostgreSQL (accessed only through Cloud Functions)** — relational business data where relationships, constraints, and relational reporting are important. The app never talks to the database directly; see section 21c.
- **Cloud Firestore** — high-growth or event-oriented data where document access patterns are a better fit.
- **Firebase Storage** — photos, documents, receipts, and other binary files.
- **Trusted server-side functions/services** — privileged or security-sensitive operations when required.

Do not convert the architecture into Firestore-only or PostgreSQL-only without an explicit architectural decision.

The exact PostgreSQL/Firestore boundary is finalized feature by feature. Data volume alone is not sufficient reason to choose one store.

Every business datum must have **one authoritative source of truth**. If a derived projection or cache is introduced in the other store, its owner and synchronization strategy must be documented.

Do not assume a single atomic transaction can span PostgreSQL and Firestore. Cross-store workflows must be designed explicitly when they arise.

## 10. Data Access Rules

UI widgets must not know whether a repository is using:

- Mock data
- PostgreSQL
- Firestore
- Firebase Storage
- A trusted server-side function

Repositories expose business-oriented operations and typed models.

Data-store-specific details remain inside concrete data-source/repository implementations.

Avoid generic repository APIs that merely mirror database CRUD. Prefer operations that express the feature's needs clearly.

## 11. Organization and Branch Scoping

Customer data queries are always scoped to the user's single organization.

There is no customer-side organization switching, so code should not introduce unnecessary organization-switching state or cache-reset flows.

Branch Manager access is additionally scoped to the set of assigned branches.

When a Branch Manager selects an active branch:

- Branch-scoped state uses that branch ID.
- Employee, attendance, returns, and other branch-scoped queries use that context.
- Changing branches invalidates / refreshes branch-scoped state as needed.
- Data from the previous branch must not remain displayed under the new branch context.

Backend authorization remains authoritative. UI filtering alone is not a security boundary.

## 12. Responsive & Adaptive Strategy

WorkAxis treats **smartphone, tablet, and web layouts as intentional experiences**, not scaled copies of one another.

Centralized default breakpoints:

- **Compact (`<600dp`)** — smartphone-oriented layouts.
- **Medium (`600–839dp`)** — tablet-oriented layouts.
- **Expanded (`≥840dp`)** — large tablet / web-oriented layouts.

### Compact / Smartphone

Prefer:

- Single-column layouts
- Collapsible navigation drawer opened via hamburger menu
- Compact cards and list rows
- Full-screen forms where appropriate
- Horizontal carousels for selected dashboard summaries when established by the Stitch design
- Touch-friendly controls
- Minimal vertical clutter

Do not compress desktop dashboards into a phone screen.

### Medium / Tablet

Prefer:

- Collapsible navigation drawer opened via hamburger menu
- Wider content regions
- Multiple columns where useful
- Horizontal summary rows/carousels where established by design
- List/detail composition when appropriate

Do not simply stretch smartphone cards.

### Expanded / Large Tablet and Web

Prefer:

- Persistent side navigation when appropriate
- Multi-column layouts
- Master-detail patterns
- Wider structured lists and forms
- Comfortable maximum content widths

On sufficiently wide web layouts, avoid unnecessary horizontal carousels when all relevant summary information fits cleanly.

Web does not require feature parity with Android when a specific capability is disproportionately complex or inappropriate in the browser. Such exclusions are decided feature by feature and must not silently remove core business requirements from Android.

## 13. Stitch Design Integration

Approved Google Stitch screens are the visual and interaction source of truth for implemented screens.

When a Stitch design exists:

- Match its information hierarchy and visual language closely.
- Implement smartphone and tablet behavior intentionally.
- Do not blindly reproduce desktop composition on mobile.
- Reuse centralized Material 3 theme and design tokens rather than hardcoding generated styles into individual widgets.
- Adapt implementation details when necessary for accessibility, responsiveness, or Flutter platform conventions without unnecessarily redesigning the approved screen.

## 14. Security Boundaries

- Authentication success does not automatically grant unrestricted application access.
- Role, organization, branch, and permission checks must be enforced beyond UI visibility.
- Never place Firebase administrative credentials or service-account secrets in the Flutter application.
- Never log passwords, authentication tokens, sensitive documents, or other secrets.
- Sensitive business data must be exposed only to roles authorized to see it.
- Backend rules / trusted services remain authoritative for privileged mutations.

## 16. Session Lifecycle

App-lifetime controllers hold per-user data, so the session boundary is explicit:

- `AuthController.init()` runs once at startup (`WorkAxisApp.initState`). While it restores the previous session (`getCurrentUser()`) `isInitializing` is true and the router shows `SplashScreen` (`/initializing`) instead of redirecting. After init it subscribes to `authStateChanges()` (cancelled in `dispose`). A provider-side sign-out (revoked token, disabled account) ends the session; a stream *error* is logged and never treated as a sign-out. Non-null stream events never sign a user in: only `signIn()` does, because it enforces all checks.
- `AccessController` takes an `onResolved` callback that initialises `BranchContextController` *before* listeners are notified, so the router never sees "access resolved, branch not yet initialised". Every resolve carries a generation token; `clear()` invalidates in-flight resolutions so user A's context can never land after user B signs in.
- `SessionController` (`lib/app/session/`) is the single sign-out path (shell, verification, branch selection, no-branch and profile screens). `signOut()` starts `AuthController.signOut()` (which nulls the user synchronously and then calls the identity provider inside try/catch), clears access and branch context, and calls `reset()` on every feature controller. Provider failures are logged; local state is wiped regardless. Identity-provider-initiated sign-out runs the same cleanup.
- Every feature controller implements `SessionScoped.reset()`: it invalidates in-flight requests, restores the initial state and clears filters/queries/errors. `SessionController` also resets the branch-scoped controllers (branch dashboard, attendance, returns, leaves, members, reports) whenever `BranchContextController.activeBranch` changes, so data from the previous branch is never shown under the new one.
- Screens that show summaries (Employee Home, Organization Home) load on entry rather than only when status is `initial`.
- Employee Home is the exception to a full reload: on a return visit `EmployeeHomeController.openHome` reuses the summary already loaded for the same user and branch. A summary under 30 seconds old (`EmployeeHomeController.freshFor`) is shown as is; an older one stays on screen while a silent refresh runs (no loading state, errors ignored, dropped if a newer request starts). A first visit, or a different user or branch, loads normally with the spinner. `reset()` clears the summary and its load key on sign-out, so another user's data is never shown. Pull-to-refresh and retry still call `loadHomeSummary`, which always reloads.

### Stale responses

Mutating controllers capture a session/branch epoch before calling repositories and check it before every state update, error/finalization and follow-up load. Settings persistence callbacks apply values only while their save token remains current. Auth initialization never creates a subscription after disposal.

Controllers that load asynchronously use `RequestGeneration` (`lib/core/state/`): `final token = _requests.next(); ... if (!_requests.isCurrent(token)) return;`. `PlatformOrganizationsController` keeps separate list and detail state (`isListLoading`/`listErrorMessage` vs `isDetailLoading`/`detailErrorMessage`); `isLoading`/`errorMessage` remain as legacy combined getters until screens migrate. `OrganizationMembersController.setQuery` is debounced (300 ms). Controllers expose their current filter/query so screens seed their text fields from them.

## 17. Routing Guards (current)

`resolveRedirect` in `app_router.dart` is a pure function, unit-tested per role:

1. Initializing -> `/initializing`.
2. Unauthenticated -> `/signin`.
3. Authenticated on `/signin` or splash -> `/verify-access`; access unresolved -> `/verify-access`.
4. A Branch Manager without an active branch is always gated: no active assigned branch -> `/no-branch-assigned`, otherwise `/select-branch`.
5. `/select-branch` is Branch-Manager-only; `/verify-access` and `/no-branch-assigned` redirect away once resolved.
6. Role-area protection (`redirectForRoleRoute`), including the Owner-only `/platform/users`.

Unknown locations render `RouteErrorScreen`. Role destination lists live in `lib/app/routing/role_destinations.dart`. A deep link is not preserved across a session restore (the user lands on their role workspace).

## 18. Error Handling

Repositories and infrastructure may throw anything; presentation shows only safe text.

- `AppException` (`lib/core/errors/app_exceptions.dart`) carries a developer-facing `message` and a user-safe `userMessage`. Types: `AuthenticationException`, `AccessResolutionException`, `BranchAuthorizationException`, `AccessDeniedException`, `NotFoundException`, `DatabaseException`, `NetworkException`, `RequestTimeoutException`.
- `mapBackendError(error, [stackTrace])` (`backend_error_mapper.dart`) maps `FirebaseException`, `FirebaseAuthException` and callable errors raised by the `dataOp` gateway (`FirebaseFunctionsException` codes, via `functions_error_mapper.dart`) to those types and logs the raw error through `dart:developer` (never `print`). Unknown errors become a generic `DatabaseException`.
- `userMessageFor(error, stackTrace, fallback: ...)` is what controllers call: typed failures with a specific category show their `userMessage`; raw exceptions collapse to the controller's fallback text. Controllers never interpolate `$e`/`toString()`.
- Load errors (`errorMessage`) are separate from action errors (`actionErrorMessage`, `clearActionError()`), so a failed submit never replaces a loaded list.
- Authentication fails closed: `FirebaseAuthRepository` denies a missing profile or unknown role/status, returns the same "Invalid username or password." for unknown identifiers and wrong passwords, and surfaces transient failures from `getCurrentUser`/`authStateChanges` instead of reporting "signed out".

## 19. Clock, Formatting and Theme Tokens

- `lib/core/time/clock.dart`: `typedef Now = DateTime Function()` plus `Clock` (`Clock.fixed(...)` for tests). Controllers that need "today" (e.g. `AttendanceController`) take a `Now`; tests use `test/helpers/fixed_clock.dart`. Business-critical timestamps must still be server-confirmed once the backend is connected.
- `AppFormatters` (`lib/core/formatting/date_time_formatters.dart`): cached `DateFormat`/`NumberFormat` helpers with one canonical `formatTime` (`h:mm a`), dates and INR currency. Do not construct formatters in `build()`.
- Tokens: `AppColors.kpi*` (semantic KPI triplets and slate neutrals), `AppColors.consoleBadge*`, `AppShadows.card`/`topBar`, and named content breakpoints in `AppBreakpoints` (`formSplit`, `wideContent`, `detailsSplit`, `wideTable`, `employeeHomeWide`, `sidebarWidth`, `topBarHeight`).
- Core widgets: `AppButton` keeps variant colors and a visible spinner while loading; `AppKpiCard` has a minimum height and scales its value; `ResponsiveKpiSection` and `AppPageHeader` choose their layout from `ContentWidthScope` (the width left after the sidebar, published by the shell and `ResponsivePageContent`) instead of the screen width. A `LayoutBuilder` is deliberately not used there because these widgets are embedded in `IntrinsicHeight`.

## 20. App Wiring

`WorkAxisApp` takes one required `BackendRepositories` value (`repositories:`) built by `BackendFactory`. There are no per-repository mock defaults, so a mock and a production repository can never be mixed by omission. `BackendFactory.createMockRepositories({delay})` is the single place where mock fixtures are shared (one `MockAccessDataSource`, one `MockPlatformOrganizationsDataSource`); tests use `test/helpers/test_backend.dart`. `main()` calls `BackendConfig.assertReleaseSafe()` (a release build with the mock backend throws) and lets a Firebase initialisation failure propagate. After Firebase initialization, Firebase mode passes `FirebaseAuth.instance` and `FirebaseFirestore.instance` into `BackendFactory`; repositories that read profile projections therefore receive the live Firestore client. Sign-in quick-fill accounts are shown only when `BackendConfig.isMock && kDebugMode`, and come from `MockAuthDataSource.demoAccounts`; the mock backend has no universal password.

`AuthenticationRepository.changePassword({currentPassword, newPassword})` re-authenticates (Firebase: `reauthenticateWithCredential` + `updatePassword`) before applying the change; `AuthController.changePassword` exposes the result to the profile screen.

### Shell

`AdaptiveAppShell` picks `ExpandedShell` (>= 840dp: `ShellSidebar` + `TopConsoleBar`) or `CompactShell` (app bar + `AppNavigationDrawer`). `BranchContextCard`, `OrgScopeCard`, `NavTile` and `UserProfileMenu` are shared by the sidebar and drawer. Identity text comes only from the access context; nothing is shown until it resolves. Selected navigation items expose `Semantics(selected: true)` and all icon actions are at least 48dp with tooltips.

## 21. Accounts, Organizations and Branches Data Layer

Applies to `access`, `authentication`, `employees`, `platform_users`, `platform_organizations` and `branches`. Server contract: `docs/backend-api.md`.

**Remote data sources.** Each SQL-backed repository depends on a thin `*RemoteDataSource` interface (`AccessRemoteDataSource`, `OrganizationMembersRemoteDataSource`, `PlatformUsersRemoteDataSource`, `PlatformOrganizationsRemoteDataSource`, `BranchesRemoteDataSource`) with one `SqlConnect*RemoteDataSource` implementation (the `SqlConnect` prefix is a legacy name; they now call the `DataGateway`) that is the only code touching the backend. Repositories hold the rules and error mapping, so they are unit-tested with in-memory fakes (`test/helpers/fake_*`). Identity writes never use the data gateway or Firestore from the client: `AccountCallables` wraps `provisionUser`, `updateUserAccount`, `resetUserPassword` and `setUserStatus`; organization status uses `setOrganizationStatus`; kiosk codes use `createKioskPairingToken`. Branch fields and manager assignments use `saveBranch`, an Org Admin callable with one SQL transaction; direct branch mutations are closed to clients. The transaction rechecks manager scope, unchanged assignments and the last-branch invariant before writing. Create drafts carry a stable request ID; SQL stores its server-derived creation key and payload fingerprint to recognize retries without duplicate branches. `BackendFactory` injects `FirebaseCallableFunctions` (lazy, region `asia-south1`); mocks stay hermetic.

**Sign-in.** `FirebaseAuthRepository` resolves username/email/phone through `resolveLoginIdentifier` (never reads `user_aliases`). Role, organization and status come from ID-token custom claims and fail closed when missing or unknown. The profile document supplies display fields only. Any identifier failure shows "Invalid username or password."; network and rate-limit failures show their own safe text.

**Access.** `AccessResolver` (pure) is shared by `MockAccessRepository` and `SqlConnectAccessRepository`: members and organizations must be active; Organization Admins are organization-wide (all active branches in `assignedBranches`, no `activeBranch`); Branch Managers get their active assigned branches (one is auto-selected); Employees get their active assigned branches and work in the first. The production repository additionally cross-checks the token role/organization and member status against `GetMyMember` (SQL is authoritative) and takes assignments from `ListMyBranchAssignments`. `validateBranchAccess` denies on any error. Permissions are the `AppPermission` enum via `AppPermissionSet.forRole`.

**Policies shared by mock and real.** `OrganizationMemberPolicy` (who may create/edit/suspend whom; edits preserve role and other branches), `PlatformAdministratorValidator`, `OrganizationValidator`, `BranchManagementPolicy` and `BranchGeofenceValidator` (radius 25-5000 m, optional coordinates, (0,0) rejected). Validation failures are `ValidationException` with user-safe text. Email and phone are optional aliases (`ContactValidators`); synthetic `*.invalid` login emails are never displayed (`LoginEmail`).

**Pagination.** Lists use `PageResult` (`items`, `total`, `offset`, `hasMore`) with server-side `limit/offset` and filters (`ListMembersByOrgPaged`, `ListMembersByBranchPaged`, `ListPlatformMembersPaged`, `ListOrganizationsPaged`). Summary counts come from aggregate queries (`GetPlatformStats`, `GetOrganizationStats`), never from downloading lists. Controllers expose `loadMore()` and apply search/status filters instantly to loaded rows, reloading from the server (debounced) when the loaded rows are not the complete result.

**Ids.** The server assigns all entity ids. The only client-generated identifier is the per-create `requestId` idempotency key (`RequestIds.uuidV4`, secure random), reused when the same create is retried.

**Tests.** `test/contracts/*_contract.dart` define behaviour once per repository interface (access, members, platform users, organizations, branches) and run against the mock and against the production repository wired to fakes.
## 21a. Operational Data Layer (attendance, returns, leaves, dashboards, reports, settings)

Repositories take the caller's `UserAccessContext` (and the active branch where relevant) and derive organization and branch from it; there are no magic ids, and no repository substitutes fabricated numbers for a failure. Every method maps errors through `mapBackendError`, so UI text is always safe.

- **Business day.** `lib/core/time/business_time.dart` holds `kBusinessTimeZone = 'Asia/Kolkata'` (UTC+05:30, same as `BUSINESS_TIMEZONE` in `functions/src/config.ts`) and `BusinessTime` (`dateOf`, `today(now)`, `keyOfInstant`, `keyOfDate`, `startOfDay`). `workDateString` keys are always computed through it from the injected `Now`, never from the device-local date. Attendance dates passed to repositories are business calendar dates; `AttendanceController` defaults to `BusinessTime.today`.
- **Attendance** (`FirestoreAttendanceRepository`): reads are constrained by organization, active assigned branch or own UID and traverse every 500-document page with a document-ID cursor; the list contract returns the complete scoped day so KPI totals are complete. Group check-ins use `recordGroupAttendance` only; Firestore rules deny all direct attendance/audit creates. The callable checks authoritative SQL caller/branch/employee membership, rejects duplicate attendees and already-recorded daily IDs in a Firestore transaction, and uses a stable request ID plus payload fingerprint for retry safety. It validates the explicitly zoned effective check-in time against the selected business date, server clock and six-day backdate window, and records `createdAt` separately with server time. Group forms convert business-calendar date/time through `BusinessTime.startOfDay`, independent of the device timezone. Employee names come from SQL, never client input.
- **Employee Home and Branch Manager self-attendance**: EmployeeHomeRepository takes UserAccessContext; the real repository reads the caller's own entry for today and records punches through the `recordAttendancePunch` callable. The trusted `getAttendanceSelfiePolicy` callable returns selfie, GPS, break, manager-attendance, and organization default-radius policy without exposing the full settings document. Employees may self-punch; Branch Managers may do so only when `requireBranchManagerAttendance` is enabled in organization settings. That setting defaults to false. The punch callable rechecks the manager setting and all attendance policies in the same transaction as the attendance update, applying a positive branch radius or falling back to the organization radius (150 m if unset or invalid). When GPS is disabled, self-service punches do not request a fix and skip geofence validation. When selfie verification is enabled, the app captures a front-camera selfie for each enabled self-service check-in, check-out, break start, and resume action; the callable validates the uploaded object before saving its reference to the corresponding punch or break event. AttendanceDetailsScreen shows timestamps and selfie previews; Storage reads are limited to Organization Admins and managers assigned to the selfie path's branch, plus the user whose selfie it is. Manager-recorded group attendance remains outside selfie capture. Device location remains behind GatewayAttendanceLocationProvider and DeviceLocationGateway; GeolocatorDeviceLocationGateway is the only code that touches the geolocator plugin, and BackendFactory wires it for Firebase mode. The mock repository needs no provider. EmployeeHomeSimulator is implemented by the mock only and demo controls render only in debug builds. Fields the backend does not hold are EmployeeHomeSummary.unavailable / null.
- **Employee Home and My Attendance layout** (12 December 2026): Employee Home shows the punch card, checkout corrections, the geofence card and Today's Assignment. The monthly Attendance Summary card (`AttendanceSummaryCard`, in `features/employee_home`) and the My Returns card were removed from Home (the returns card widget was deleted; Home still loads the returns counts, which nothing shows). The employee's My Attendance page (`AttendanceOperationsScreen`) shows the summary card through `MyAttendanceSummarySection`, which reads `EmployeeHomeController.summary` and asks for a load once if the page is opened before Home has loaded. Tests that build the employee attendance page must provide `EmployeeHomeController`. The card shows the monthly performance index and Present, Late, Absent and Needs review counts. `MonthlyAttendanceSummaryCalculator` computes them from the effective schedules and the month's entries; Needs review counts days (not sessions) that have at least one session with review status `needsReview`. Managers and org admins keep the three day KPI cards (On time, Late arrivals, Needs review); employees do not. `AttendanceDateSelector` offers the Today and Yesterday chips plus a date picker covering the last 366 days (never a future day); the selected business date drives `AttendanceController.loadAttendance`.
- **Returns**: `ReturnsScope` (domain) holds the shared authorization rules used by the mock and the real repository. Employees use `ListMyReturns`, Branch Managers `ListReturnsByBranchPaged` for the active branch, Org Admins `ListReturnsByOrgPaged` (optionally narrowed to a branch). Lists are paged on the server: the screen loads one page (25 rows) and appends more with "Load more", and status filters, search text and a Branch Manager's queue (own returns vs. others') are applied by the server. KPI tiles and filter chips use `GetReturnStatusCounts`, so totals cover every page; detail and edit pages that open a return outside the loaded pages read it with `GetReturnById`. Leave requests (`GetLeaveStatusCounts`, one server list per Branch Manager queue) and assets (server search, one list per Branch Manager queue) follow the same pattern. Employees and Branch Managers can edit their own pending return; the trusted `UpdateReturnRecord` operation checks ownership and pending status, so approved and rejected returns cannot be changed. A multi-line bill is submitted with one `SubmitReturnBatch` call, which saves every line in a single SQL transaction. The bill number and business return date are stored on each line (`011_return_bill_details.sql`); rows saved before that migration fall back to the invoice number and `created_at`. An optional price per unit (INR) is stored in `return_record.unit_price` (`017_return_unit_price.sql`); the line total is derived as quantity × unit price, and older rows simply have no price. `SubmitReturn`, `SubmitReturnBatch`, `UpdateReturnRecord`, and `UpdateReturnRecordReview` take no submitter or reviewer identity; the server derives it. The seam `ReturnsRemote` is faked in tests.
- **Leaves**: `LeaveScope` applies shared client-side rules to the mock and SQL repositories, with `dataOp` repeating authorization against its SQL-resolved actor. Employees and Branch Managers submit for an active assigned branch; employees see their own requests, Branch Managers see their own requests plus employee requests for the active branch, and Organization Admins see organization requests. A Branch Manager may review employee requests in the active assigned branch; only an Organization Admin may review a Branch Manager's request. Applicants may update pending requests only. Approved requests are immutable in the API and protected by a PostgreSQL update trigger. `functions/db/migrations/005_leave_requests.sql` owns the relational schema.
- **Assets**: assets, assignment snapshots, and acknowledgment state are authoritative in PostgreSQL. The `requireEmployeeAssetAcknowledgement` policy is stored in the organization's Firestore settings document and read by trusted `dataOp` code when an asset is created or transferred. With the policy enabled, the asset enters `pending`; only its assigned Employee can acknowledge it, and SQL records the Firebase UID, name snapshot, and server timestamp. Assignment/reassignment similarly records the manager UID, name snapshot, and server time; metadata-only edits preserve that attribution. The UI also displays serial number and notes when present. Older assignments keep a null assigner/time because those details were not previously recorded. With policy disabled, new assignments are `not_required`. The setting affects new assignments/transfers only; existing assets are not retroactively changed, and an already-pending acknowledgment remains pending if the organization later turns the policy off. Managers cannot set acknowledgment fields. Branch Manager operations remain scoped to the active managed branch. Only active members can be handed an asset (new assignment, transfer, or re-issue after return); a suspended member keeps assets they already hold, which managers can still edit or mark returned. Migrations `006_asset_acknowledgement.sql` and `007_asset_assignment_details.sql` own acknowledgment state and audit snapshots.
- **Dashboards**: `dataOp` SQL aggregates (`GetOrganizationDashboardCounts`, `GetBranchStats`, `GetPlatformStats`, `GetOrganizationStats` for the 5 most recent organizations) plus Firestore count queries (`AttendanceDayCounter`) for today's attendance. Scheduled headcounts are filtered through effective schedule history in Asia/Kolkata, so recurring weekly days off do not inflate absences. `AttentionItem` is a pure domain model (`AttentionKind`/`AttentionSeverity`); `attention_item_presentation.dart` maps it to icons and `StatusType`. `AttendanceSummary.onLeave` is null (no leave data); per-branch adherence snapshots are not provided.
- **Reports**: return totals per branch and per reason come from `GetReturnCountsByBranch` (Org Admin, whole organization) or `GetBranchStats` (Branch Manager, or an Org Admin narrowed to one branch), both scoped by optional `$from`/`$to` (`[from, to)` in the business timezone). Preset periods and inclusive custom date ranges resolve to the same timestamp filters, so `returnCountsCoverPeriod` is true and `returnCategories` is filled (percentages of the filtered total; unknown legacy reasons count as Other). Organization return volume sums the authoritative aggregate, including history from suspended branches; active branch assignments do not restrict historical organization totals. Attendance rates, hours, exceptions and trends are null/empty until the backend can compute them. `ReportPeriod` includes preset periods and the custom-range selection.
- **Settings**: SettingsRepository (mock in memory; FirestoreSettingsRepository on organization_settings/{orgId} and platform_settings/global), typed OrganizationSettings/PlatformSettings with SettingsValidators (geofence 10-5000 m, grace 0-120 min, session timeout 5-1440 min, lockout attempts 3-10), and SettingsController (load/save, field errors, lastSaveSucceeded, SessionScoped). Organization Admins manage organization settings; platform roles read and only the Platform Owner writes platform settings. Missing asset acknowledgment and attendance selfie settings default to enabled; explicit saved false values are preserved. Branch Manager self-attendance defaults to disabled and is enabled per organization. GPS requirement, break recording, and the two operational-digest preferences are editable and saved. GPS, break, and Branch Manager self-attendance settings are enforced by the attendance callable; operational-digest preferences currently have no dispatch job wired to them. Organization radius is used as the attendance geofence fallback when a branch has no positive radius. Firestore rules enforce the organization settings field whitelist and audit checks; platform_settings/global is writable only by platformOwner with the same checks and numeric ranges.
- **Test seams**: remote interfaces (`ReturnsRemote`, `OrganizationDashboardRemote`, `BranchDashboardRemote`, `PlatformDashboardRemote`, `ReportsRemote`) wrap the `DataGateway`; Firestore-backed repositories are tested with `FakeFirebaseFirestore`; the punch callable with a fake `CallableFunctions`. Contract suites run the same assertions against the mock and the real repository.

**Dependency note - `geolocator` (^14).** When an organization's GPS policy is enabled, attendance punches need a real GPS fix with accuracy for server-side geofence validation (AGENTS 28). Flutter has no built-in geolocation API, and `geolocator` is the maintained federated plugin covering all three targets (Android, iOS, and web through `geolocator_web`) with one permission/service/accuracy/timeout API, so a single package replaces three platform integrations. It is isolated behind `DeviceLocationGateway`; nothing else imports it. Platform config: Android `ACCESS_FINE_LOCATION`/`ACCESS_COARSE_LOCATION`, iOS `NSLocationWhenInUseUsageDescription`; the web build prompts through the browser and requires HTTPS (or localhost).

## 21b. Attachments (photos and documents)

`AttachmentStorage` (`lib/core/storage/`) is the contract for images: `upload(localPath, organizationId, kind)` returns a storage reference and `resolveUrl(reference)` returns a loadable URL. `FirebaseAttachmentStorage` writes JPEG/PNG files to the dedicated `workaxis-app-attachments` bucket in Firebase project `workaxis-app` (`BackendConfig.attachmentsBucket`; the project is not shared with OmniRetail, and `storage.rules` governs the bucket). Profile photos, Aadhaar documents, return bills, attendance selfies, and off-site evidence have a 5 MB limit; organization logos in `organizations/{orgId}/logo/` have a 2 MB limit. Scoped paths include the branch and employee IDs where Storage rules need them. `MockAttachmentStorage` keeps the local path. Only storage references are persisted, never device paths or long-lived download links.

Before Firebase uploads, `FlutterAttachmentImageCompressor` uses `flutter_image_compress` to produce JPEG at quality 85 within a 1920×1920 aspect-preserving bound. This byte-based API is used on Android and web. PNG organization logos stay PNG to preserve transparency; other PNG uploads are converted to JPEG when compression succeeds. If compression fails or would increase a recognized JPEG/PNG, the original bytes and matching content type are used. Size limits are checked against the final upload bytes and remain aligned with the stricter `<` limits in `storage.rules`. EXIF copying stays disabled so camera/location metadata is not uploaded.

Repositories upload before they save: `SqlConnectOrganizationMembersRepository.saveMember` and `SqlConnectReturnsRepository.submitReturnBatch` call `AttachmentUploader.ensureStored`, which uploads only fresh local picks and remembers the result per local path so a retried save does not upload twice. Widgets show images through `AttachmentImage`, which handles local files, URLs and stored references (resolved via the provided `AttachmentStorage`).

`storage.rules` (registered in `firebase.json`) make objects create-only. Profile photos and return bills are readable by users of the same organization; Aadhaar documents only by that organization's Organization Admins and Branch Managers. Attendance selfies are readable by the Organization Admin, a Branch Manager assigned to the selfie path's branch, and the employee whose UID is in the path; employee uploads are restricted to their own UID and assigned branches. Rules are deployed to that bucket but not emulator-tested. Dependencies: `firebase_storage` for Cloud Storage and `flutter_image_compress` for on-device/browser compression. On web the bucket may need CORS configured for image display.

## 21c. Data Layer and Hosting Portability

**Seam.** All relational access in Cloud Functions goes through `SqlExecutor` (`functions/src/db/executor.ts`: `query` and `transaction`). `PgExecutor` implements it over a `pg` pool; `getDb()` (`functions/src/db/index.ts`) builds the pool once per instance from `readDbSettings()` (`connection.ts`). `DB_MODE=cloudsql` uses the Cloud SQL Node connector with IAM database authentication (no password); `DB_MODE=tcp` connects to any PostgreSQL through `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD` and `DB_SSL`. `DB_SSL=true` (the default) verifies the server certificate and host name against the public CAs, or against `DB_SSL_CA` (PEM text, for a private CA such as a self-managed server); `DB_SSL=no-verify` encrypts without verifying the server and logs a warning; `DB_SSL=false` disables TLS and is only for a private network. `db/migrate.mjs` applies the same rules. `DB_NAME` and `DB_POOL_MAX` apply to both. Tests swap in `FakeDb` through `setDbForTests`. Server internals (`functions/src/sql/members.ts`, `branches.ts`, `branchSave.ts`) use the same executor.

**Gateway.** The app reads and writes relational data through one callable, `dataOp` (`functions/src/handlers/dataOp.ts`), with request `{ op, vars }` and response `{ data }`. Flutter calls it through `DataGateway` / `CallableDataGateway` (`lib/core/backend/data_gateway.dart`); the remote data sources depend on that contract and are faked in tests. Operations are registered by name in `functions/src/data/registry.ts` and implemented in `functions/src/data/ops/*.ts`. The catalogue is in `docs/backend-api.md` section 3.

**Authorization model.** `resolveActor` loads the caller (role, organization, active branch ids, status) from SQL on every call, not from token claims, so a suspension or role change applies immediately. Each operation authorizes itself with the helpers in `functions/src/data/authz.ts` (`requirePlatform`, `requireRole`, `requireOrgAdminScope`, `requireManagedBranch`) before touching data, and scopes its queries by the verified organization or branch. Variables are validated and bounded by `vars.ts` / `util/input`; SQL is always parameterized. There is no generic query operation, and identity writes (members, assignments, role, status) remain callables, not `dataOp` operations.

**Moving from Cloud SQL to a self-hosted PostgreSQL VM.** No application code changes; only configuration and data move.

1. Provision PostgreSQL (same major version as the source, currently 18) on the VM with TLS enabled (server certificate, `ssl = on`, `hostssl` rules in `pg_hba.conf`, password auth `scram-sha-256`).
2. Create the database and an application role: `CREATE DATABASE workaxis;` and `CREATE ROLE workaxis_app LOGIN PASSWORD '...';`. Grant the runtime privileges listed in `functions/db/README.md` (CONNECT, USAGE, SELECT/INSERT/UPDATE/DELETE, default privileges).
3. Create the schema: from `functions/`, run `DB_MODE=tcp DB_HOST=... DB_PORT=5432 DB_NAME=workaxis DB_USER=<owner role> DB_PASSWORD=... DB_SSL=true node db/migrate.mjs`.
4. Copy the data from the Cloud SQL database, for example `pg_dump --data-only --format=custom --no-owner` against Cloud SQL (via the Cloud SQL Auth Proxy) and `pg_restore --data-only --no-owner` into the VM database. Stop writes during the cut-over, or accept that rows written after the dump are lost. Verify row counts per table.
5. Set the function environment (`functions/.env.<project>`): `DB_MODE=tcp`, `DB_HOST`, `DB_PORT`, `DB_USER=workaxis_app`, `DB_NAME=workaxis`, `DB_SSL=true`, plus `DB_SSL_CA` with the server's CA certificate if it is not signed by a public CA. Provide `DB_PASSWORD` through Secret Manager (a `defineSecret` binding on the functions) or, less safely, the `.env` file; never commit it. Remove `DB_INSTANCE_CONNECTION_NAME`.
6. Network access: the VM firewall must admit only the functions' egress. Cloud Functions have no static egress IP by default, so a source-IP allow-list is not possible as-is. The options are (a) a Serverless VPC Access connector (or direct VPC egress) plus Cloud NAT with a reserved static IP, then allow only that IP, which adds cost and a moving part; or (b) accept a public listener restricted by TLS plus a strong password and `pg_hba.conf` limits, which is weaker because any host that learns the credentials can connect. Prefer (a) for production.
7. Redeploy: `firebase deploy --only functions` (or restart the instances) so the new settings apply. Smoke-test sign-in and one list screen, then retire the Cloud SQL database.

**Known constraints.**

- The current instance is a shared `db-f1-micro` Cloud SQL instance with a low connection ceiling, so `DB_POOL_MAX` is 3 and `MAX_INSTANCES` is 5 (at most about 15 connections from WorkAxis). Raise them only together with the instance tier.
- Name search uses `ILIKE` with escaped `%`/`_`; there is no full-text or trigram index, so very large tables will need one.
- Entity ids are generated in SQL (`gen_random_uuid()::text`), except the legacy client-supplied return id on `CreateReturnRecord`.
- Cloud SQL IAM authentication and the connector are Google-specific; `DB_MODE=tcp` is the portability path and needs a password and TLS you manage.

## 22. Architecture Change Policy

Before making a significant architectural change:

1. Inspect the current implementation.
2. Read `AGENTS.md` and this document.
3. Explain why the existing approach is insufficient.
4. Avoid introducing a competing pattern alongside an existing one without justification.
5. Update this document after the change is accepted and implemented.

This document must describe **actual current architecture**, not aspirational features that have not been adopted.


## Audit remediation: identity consistency and unavailable settings

Account updates explicitly distinguish omitted email from `email: null` (clear the alias and use the synthetic login email). Member fields and assignments commit together in SQL. Alias/Auth failures compensate existing alias targets as well as newly reserved aliases. Before cross-store writes, trusted functions create server-only `identity_sync_jobs` records containing the UID and candidate alias keys, never passwords. After SQL commits, projection failures leave a durable job and return saved/pending instead of claiming the business edit failed. `reconcileIdentitySync` runs every minute, projects the latest authoritative SQL record onto Auth/aliases/profile and retries failed jobs with backoff. Jobs wait three minutes before first reconciliation to avoid racing an active callable. Per-UID Firestore leases serialize account edits, branch changes and reconciliation; cleanup failures rely on lease expiry and never turn a committed save into a failure. All job/lease collections are default-denied to clients. The callable and rules changes (and any SQL migration) must be deployed together; no deployment is part of local validation.

Organization deletion suspends the organization before loading its members, then writes a minimal `organization_deletion_markers/{organizationId}` tombstone. New provisioning claims check that marker in the same Firestore transaction that claims their idempotency record, preventing a late ledger write after cleanup. Member creation also locks and checks the organization row inside its SQL transaction, so deletion either sees a committed new member or prevents the insert. The tombstone intentionally retains only the organization ID and start timestamp. Deletion clears queued identity-sync jobs and releases their queued alias keys while holding the member's identity lease, so a reconciliation already in progress cannot restore deleted profile data. Provisioning idempotency records now carry caller UID and organization ID; organization and individual-member deletion remove records by organization, member UID, and legacy caller-UID document prefixes. Each cleanup step remains idempotent and SQL deletion stays last so a failed external cleanup can be retried.

  Unavailable policy controls are read-only and described as saved preferences: session timeout, lockout/complexity, maintenance broadcast, geofence and grace period defaults, and notification automation do not claim runtime enforcement. The asset acknowledgment and attendance selfie policies are enforced by the server. Organization contact details remain editable. This preserves the mock-first scope without inventing enforcement. Employee Home has an explicit checkout action in both checked-in and on-break states. Organization list counts not returned by SQL are nullable and displayed as unavailable, not zero. Header actions stack at increased text scales while title typography retains its form-factor sizing.

Local validation includes Flutter unit/widget/app flows, Node domain/recovery tests, and Node tests under `functions/src/test` that run SQL-facing code against `FakeDb` (an in-memory `SqlExecutor`, `functions/src/test/fakeDb.ts`) via `npm --prefix functions test`. They cover the `dataOp` operations and their authorization, transaction rollback, clearing coordinates, branch-save retry metadata and member/organization SQL. Real-Postgres behaviour (constraint names, `ILIKE`, locking) is exercised only by migrating a scratch database with `functions/db/migrate.mjs`.

## 23. Off-site Work Tracking

Off-site work is a branch-scoped assignment feature separate from attendance.
Its Flutter implementation lives under `lib/features/off_site_work/` with a
typed assignment/event model, repository contract, mock and SQL-backed
repositories, controller, role routes, and responsive list/detail flows.

Assignments, assignee/assigner snapshots, destination coordinates, current
status, and milestone history are authoritative in PostgreSQL
(`off_site_work_assignment` and `off_site_work_event`, migrations
`008_off_site_work.sql` and `009_off_site_work_destination_coordinates.sql`).
The assignment form selects the destination from the shared map picker; details
offers a Directions link that opens Google Maps navigation. Older assignments
without coordinates use their saved destination text as a Maps search. `dataOp` performs
every read/write. Organization Admins can assign and review work across their
organization. Branch Managers are restricted to their active assigned branch.
Employees can read and progress only assignments assigned to their own Auth UID.
The trusted operation checks these scopes and transition order independently of
the UI.

The employee milestone sequence is `assigned → started → arrived → completed`
or `unable_to_complete → returned_to_branch`. Every employee milestone gets one
GPS fix and a server timestamp. A failed location capture leaves the assignment
unchanged so the employee can retry. The client does not apply the attendance
branch geofence to these off-site actions and does not run a background
location stream. An ordinary assignment does not write attendance records: the
employee stays checked in and checks out at the branch.

An assignment created with "Employee finishes on site"
(`finish_without_return`, migration `015_off_site_finish_without_return.sql`)
is the exception: the employee checks out at the workplace first (check-out
still needs the branch geofence), starts the assignment, and no return is
needed. When they complete it (or mark it unable to complete) the server adds
the time from start to finish to attendance as an `attendance_entries`
document with `source: "off-site-work"`, joining that shift date's overtime
calculation, so overtime counts only where an accepted overtime request
covers it (section 26). Attendance is in
Firestore and the assignment in SQL, so the entry is written after the
milestone commits and a sweep retries any that failed (see
`docs/backend-api.md`). Completion evidence can be a
note/reference or up to five JPEG/PNG photos; an assignment can make this
evidence mandatory. Photo objects are stored in Firebase Storage under
`organizations/{orgId}/off-site-work-evidence/{branchId}/{employeeUid}/{assignmentId}/`
and scoped by Storage rules to the employee and managers in their organization/
branch scope.

Organization deletion removes off-site assignments along with other relational
history and deletes all organization Storage objects. Branch deletion and
employee deletion are blocked once their off-site history exists, preserving
the assignment and event audit trail.

## 24. Employee Schedules, Attendance Sessions, and Payslips

Employee schedules and compensation are effective-dated PostgreSQL history in
`employee_schedule_history` and `employee_compensation_history` (migration
`010_employee_workforce_history.sql`). PostgreSQL is the source of truth after
backfill. New employee provisioning writes the initial schedule and salary
version; later edits use separate Schedule & Shifts and Salary tabs so those
saves do not update general employee fields. Schedule periods carry the
employee's selected recurring weekdays off and are independent of branch
assignments. Migration 014 replaced the single `weekly_day_off` column with
the `weekly_days_off` list, copying existing values; new employee schedules
start with no weekly day off unless one is selected.

Migration 010 and the backend, rules, indexes, and web deployment completed
on 22 November 2026. All customer organizations were deleted before the new
history screens went into use; the Cloud SQL `organization` table was verified
empty on that date. The legacy Firestore import callable has been removed.
New employee provisioning writes the initial SQL schedule and salary versions.

The `GetEmployeeWorkforceHistory`, `SaveEmployeeSchedule`, and
`SaveEmployeeCompensation` data operations resolve membership scope on the
server. Organization Admins are limited to their organization. Branch
Managers must provide their active assigned branch and can edit only employees
assigned there. Effective edits are today or future dated; schedule and salary
histories are independent and preserve prior versions.

Self-service attendance continues to use Firestore for its high-volume event
history. Each punch session has a distinct `attendance_entries` document, and a
server-controlled `attendance_session_state/{uid}_{workDate}` document keeps
the single-open-session invariant. Checkout is bound to that session's branch;
a later session can start at another assigned branch. Punches use the
employee's effective schedule to block all selected recurring days off. An
empty days-off list means no weekly day off. Manager group attendance uses the
same rule. Employee home aggregates worked time
across sessions and allows branch selection before each new check-in.

Organization pay settings select hours or workdays and whether overtime is
paid. Defaults are hours-based and overtime off. `GetMonthlyPayroll` applies
the effective salary, schedule, attendance, and approved-leave history for the
selected Asia/Kolkata calendar month. Organization Admin results are limited
to their organization; Branch Manager results require an active assigned
branch and include the manager plus employees in that branch. Employees can
read their own result. The Flutter Payslips page creates individual PDF
payslips and scoped monthly XLSX exports from the authorized result set; it
does not initiate payroll approval or payment.

Local validation covers payroll calculation and history operations using
`FakeDb`. Production migration and application deployment completed on
22 November 2026. New employees receive schedule and compensation history
during provisioning. Legacy Firestore history is not imported.

## 24. Shift Location Tracking (device side)

`lib/features/location_tracking/`. After check-in, the employee's Android phone
checks its position about every 30 seconds against the branch geofence. All
checking, timing and the employee warning happen on the device; the server is
called only to report an alert (outside for the organization's alert time) and
a return.

- **Pure engine** (`domain/services/shift_location_engine.dart`): a state
  machine from `TrackingState` + observations + clock to a new state and
  effects (`ShowWarning`, `QueueReport`). Rules: 2 outside observations start a
  period (dated from the first), 2 inside observations end it, an inaccurate
  fix (> 100 m) is ignored, "location off" counts as outside (`locationOff`),
  the warning and the alert fire once per period, a return is reported only
  after an alert, and breaks / off-site assignments pause counting.
- **Tracker** (`shift_location_tracker.dart`): serializes steps, persists the
  state and the report queue (`TrackingStorage`), shows the warning
  (`ShiftNotifier`) and delivers reports through `LocationAlertReporter` with an
  ordered, persisted retry queue (backoff 30 s to 5 min, forced on app resume;
  permanent rejections are dropped).
- **Controller** (`LocationTrackingController`) implements
  `AttendanceSessionObserver`; `EmployeeHomeController` calls it after every
  loaded or recorded summary, so tracking starts for an open session when the
  organization setting is on (settings arrive on `getAttendanceSelfiePolicy`),
  pauses on break, resumes after, and stops at check-out / session close /
  sign-out. `OffSiteWorkController` calls `LocationTrackingOffSiteListener` after
  a recorded milestone. Consent is stored per user and asked once before the
  first start (`LocationConsentHost` in the hero attendance card).
- **Heartbeat** (`ReportTrackingHeartbeat`): while tracking is active,
  including while paused (status `paused`), the tracker sends one heartbeat
  when a run starts and then every `trackingHeartbeatMinutes` (policy field,
  default 10) from the tick timer. Status is `inside`, `outside`,
  `unavailable` (location off) or `paused`. It is best effort: sent outside
  the serialized steps, never queued or retried (the next one replaces it),
  and a failure is only logged. It is a report, not another server call.
- **Run bookkeeping**: `TrackingState.runStartedAt` (start of the current
  continuous run), `lastActiveAt` (stamped by every observation and tick,
  saved at least every 30 s) and `previousRunEndedAt` (sent on the first
  heartbeat of a run, cleared once one succeeds). Heartbeats carry
  `trackingSince = runStartedAt`.
- **Interruption handling** (`ShiftLocationEngine.recover`, used by
  `start()`, `observe` and `tick`): if `now - lastActiveAt` exceeds 3 minutes
  the app was killed, the phone was off or it restarted. A reported outside
  period is closed with an estimated `ReturnReport` (`estimated: true`,
  `returnedAt = lastActiveAt`; the server covers the unobserved time with a
  gap alert); an unreported period, streaks and the warned flag are
  discarded, so no alert fires from stale timers. A new run begins and
  `previousRunEndedAt = lastActiveAt` goes out with the first heartbeat,
  except when paused (paused time is authorized; the pause is kept). A gap of
  3 minutes or less (a normal resume) changes nothing. State saved by an older
  version has no run fields and just starts a new run. When the gap reaches the
  alert time and counting was not paused, the employee gets one local
  notification (`ShiftNotifier.showInterruption`) and a snackbar from
  `LocationConsentHost`: "Location tracking was interrupted from 10:05 to
  11:00 (phone off or app closed). Your manager can see this." (Asia/Kolkata
  clock times).
- **Fake location**: `geolocator`'s `Position.isMocked` is carried in
  `LocationFixEvent`; a mocked fix becomes an outside observation with reason
  `mockedLocation` (never inside, no position kept), under the same 2-in-a-row
  rule and timers. The alert is sent with `reason: 'mockedLocation'`; the
  hero card indicator shows "Fake location detected" while the latest fix is
  mocked. The consent dialog tells the employee about interruptions and fake
  location.
- **Platform**: `GeolocatorLocationSource` uses geolocator's position stream
  ("while in use" access only; no background location permission).
  `BackendFactory` supplies real services on Android and
  `LocationTrackingServices.disabled()` for demo mode, web and other platforms.
- **Background service (Android)**: the tracker must not live in the app's own
  Flutter engine: that engine is destroyed with `MainActivity` (back button,
  swipe from recents, Android reclaiming it) while a foreground service can
  keep the process alive, which left a notification showing and no Dart code
  checking anything ("tracking interrupted" on return). So on Android the
  tracker runs in `flutter_background_service`'s own engine
  (`data/background/`): `trackingServiceMain` builds a `ShiftLocationTracker`
  (real geolocator source without its own foreground service, local notifier,
  `shared_preferences` storage, `GatewayLocationAlertReporter` on a
  `CallableDataGateway`, after `Firebase.initializeApp`; the signed-in user is
  the native Firebase session shared by the process) and hands it to
  `TrackerServiceHost`. The app holds a `BackgroundShiftTracking`
  (`ShiftTracking` port, which `ShiftLocationTracker` also implements for demo
  mode and tests) that sends JSON commands (`tracker_protocol.dart`: hello,
  start, pause, resume, stop, app resumed, clear notice) and mirrors the
  `TrackerSnapshot` the service sends back. Starting waits for the service's
  `ready` answer (hello handshake) so no command is lost while its engine
  boots. The host saves the followed request (`serviceRequest` key) so the
  watchdog restart after a swipe-away carries on without the app; saved
  requests older than 24 h are dropped, a service with nothing to track ends
  itself after 2 minutes, and after a stop it keeps retrying undelivered
  reports for up to 5 minutes before ending (the rest stay queued on disk for
  the next shift's service). The service is `foregroundServiceType="location"`
  with its own "Shift location checks" notification; `stopWithTask=false` is the
  plugin default. It does not survive a phone restart (that would need
  `ACCESS_BACKGROUND_LOCATION`), a force stop, or phone makers' "close all"
  that kill whole processes.
- **Dependencies**: `shared_preferences` (small persisted state/queue/consent),
  `flutter_background_service` (the tracking engine that outlives the screen)
  and `flutter_local_notifications` (the local warning). The latter is pinned
  to `^20` because 21+ require `compileSdk` 37, which the current Android
  Gradle Plugin (9.1) does not support; it also needs core library desugaring
  (enabled in `android/app/build.gradle.kts`).


## 25. Push notifications

`lib/features/push_notifications/`. The server sends Firebase Cloud Messaging
(FCM) pushes to signed-in customer users (employee, Branch Manager, Org Admin;
never platform roles) for attendance reminders/overdue/limit/corrections/
overtime, location alerts, leave, returns and off-site work. **Push only
prompts the user; the in-app banners and lists remain the record.** The
employee's on-phone location warning stays a local notification
(section 24), unchanged.

- **Android only.** `PushNotificationServices.firebase(...)` returns the
  disabled bundle unless the platform is Android; demo mode
  (`createMockRepositories`) and web always get
  `PushNotificationServices.disabled()` and the controller does nothing.
- **Layers.** Domain: ports (`PushMessaging`, `PushDisplay`,
  `DeviceTokenRegistry`, `PushRegistrationStore`), `PushMessage`,
  `PushRouteValidator`. Data: `FirebasePushMessaging` (lazy
  `FirebaseMessaging.instance`), `LocalPushDisplay`,
  `GatewayDeviceTokenRegistry`, `SharedPreferencesPushRegistrationStore`,
  disabled stand-ins. Presentation: `PushNotificationsController`, built in
  `lib/app/app.dart` and provided with `Provider`.
- **Shared local notifications.** `core/notifications/LocalNotificationsHost`
  owns the single `flutter_local_notifications` plugin (initialised once) and
  exposes notification taps; `LocalShiftNotifier` and `LocalPushDisplay` share
  it. At startup `LocalPushDisplay.prepare()` creates the Android channel
  `workaxis_alerts` ("WorkAxis alerts", high importance). The manifest also
  declares it as the FCM default channel and uses the app icon.
- **Registration lifecycle.** When `AccessController` resolves a customer
  role the controller requests the notification permission (a denial means no
  pushes, nothing else changes), reads the FCM token and calls the data
  operation `RegisterDeviceToken` (`token`, `platform: 'android'`). It
  re-registers on `onTokenRefresh`, and when the user changes. The last
  token, user id and time are kept in `shared_preferences`; an unchanged token
  and user is not sent again within 24 hours. A failed call is logged and
  retried on the next app start or sign-in. On sign-out
  `SessionController.signOut` first awaits `beforeSignOut` (bounded to 2
  seconds, failures ignored), which calls `UnregisterDeviceToken` and forgets
  the stored token, then tears the session down. A session ended by the
  identity provider (revoked/disabled account) cannot unregister; the server
  stops sending to tokens that become invalid and moves a token to the next
  user who registers it.
- **Showing messages.** In the background the system shows the notification
  payload itself (the background handler is a no-op). In the foreground
  `onMessage` is shown as a local notification on `workaxis_alerts` with the
  route as payload.
- **Taps and routes.** Backgrounded taps (`onMessageOpenedApp`), cold-start
  taps (`getInitialMessage`) and taps on foreground-shown notifications all
  go through the same path. The payload `route` is untrusted: it is followed
  only when it is a plain in-app path (starts with `/`, no `..`, scheme, host,
  query, fragment or encoded characters) whose first segment is the signed-in
  user's role area (`/employee`, `/branch-manager`, `/organization`);
  anything else opens the user's workspace home (`PushRouteValidator`). If no
  customer user is resolved yet the route is kept and opened once access
  resolves (dropped on sign-out); a Branch Manager still choosing a branch is
  sent to branch selection by the normal router guard and then to home.
- **Privacy.** Tokens and message text are never logged; only failures are
  logged, via `developer.log`.
- **Dependency.** `firebase_messaging` ^17.1.0 (matches `firebase_core` 5).
  `getToken`/`onTokenRefresh` are used although marked deprecated, because the
  server sends to classic FCM registration tokens.

## 26. Overtime requests (pre-approved overtime)

`lib/features/overtime/`. Overtime is agreed **before** it is worked. A
Branch Manager or Organization Admin asks an employee to work a window
(date, start, end, reason) and the employee accepts or declines; an employee
can equally ask for a window and a manager of their branch (or an Org Admin)
accepts or declines. The answer has to come before the window starts; a
pending request whose window started is shown as *expired* (derived by the
server). Either side can cancel a pending or accepted request until the
window starts. The old after-the-fact review of overtime (`ReviewOvertime`,
the "Overtime approvals" list, the overtime choice in the correction dialog)
has been removed.

- **Layers.** Domain: `OvertimeRequest`, `OvertimeRequestStatus`
  (pending, accepted, declined, cancelled, expired), `OvertimeInitiator`
  (employee, manager), `OvertimeRequestDraft`, `OvertimeResponse`,
  `OvertimeRepository`, and two pure services: `OvertimeActions` (who may
  respond/cancel which request; the server enforces the same rules) and
  `OvertimeWindow` (a date plus two business-clock times become the window's
  instants; an end before the start runs past midnight). Data:
  `OvertimeRemoteDataSource` + `SqlConnectOvertimeRepository` over the
  `dataOp` operations `ListOvertimeRequests`, `CreateOvertimeRequest`
  (retry-safe through `IdempotentCreates`), `RespondToOvertimeRequest` and
  `CancelOvertimeRequest`; `MockOvertimeRepository` for demo mode and tests.
  Presentation: `OvertimeController` (server-paged list with a status filter,
  `SessionScoped`, reset on sign-out and branch change; provided with
  `ChangeNotifierProvider` in `lib/app/app.dart`) and one adaptive
  `OvertimeScreen` shared by the three role areas.
- **Routes and navigation.** `/employee/overtime`,
  `/branch-manager/overtime` and `/organization/overtime`, each with an
  "Overtime" entry in its role's navigation drawer/sidebar. Push notifications
  for overtime open these screens (`PushRouteValidator` already follows any
  plain path inside the user's role area).
- **Business time.** Windows are picked and shown on the business clock
  (Asia/Kolkata) through `BusinessTime` and `AttendanceTimeFormat`, never the
  device zone; they are sent to the server as UTC instants.
- **What counts as overtime.** Only worked time inside an **accepted** window
  is paid overtime (`approvedOvertimeHours`, `overtimeStatus: approved` on the
  attendance entry, with the contributing `overtimeRequestIds`). Time worked
  beyond the scheduled hours that no accepted window covers is *extra time*
  and is not paid: attendance cards and session details show
  "`1.5h OT approved · 0.5h extra time (unpaid)`" (`OvertimeSummaryLabel`),
  where extra time = `max(0, potentialOvertimeHours - approvedOvertimeHours)`
  and `potentialOvertimeHours` now means hours worked beyond the schedule.
  `OvertimeStatus` is therefore only `none` or `approved`; older stored
  values (`pending`, `rejected`) read as `none`. A check-out correction no
  longer decides overtime; the server recomputes it from the accepted windows
  when the correction is approved.
- **Scope.** Employees see their own requests; a Branch Manager works within
  the active branch (sent as `activeBranchId`); an Org Admin sees the whole
  organization. Managers can only request overtime for active employees of
  the chosen branch with sign-in access.

## Attendance and cross-store background work

- An attendance punch can be replayed with its original request ID. The
  attendance entry, state and receipt commit in one Firestore transaction.
  Starting an off-site shift and recording online check-ins share PostgreSQL
  transaction locks keyed by employee UID.
- Employee Home displays punch controls once the attendance session and
  policy load. Optional details fill in afterward. The attendance records view
  displays the first page while the remaining records load. It waits for the
  full day before showing totals or enabling group check-in.
- Attendance sweeps recheck session IDs and deadlines in their write
  transactions. The sweep persists notification intent before delivery.
  `deliverNotifications` runs every minute with leases and bounded retries.
  Delivery is at least once. A push provider timeout after delivery can lead to
  another notification.
- SQL organization and license updates enqueue projection work in the same
  transaction. The worker refreshes Auth and Firestore using the current SQL
  state and resumes at the last completed member page. Failed members get their
  own retry jobs so the organization continues processing. Jobs scheduled for the
  business-day boundary also refresh projections when a license starts or expires.
- Returns list responses expose an opaque `nextCursor`. The first page sends
  the matching count. A continuation sends one page from the last sort key.

Apply PostgreSQL migrations 019 and 020 and publish the Firestore indexes and
TTL configuration before deploying the code that depends on them.
