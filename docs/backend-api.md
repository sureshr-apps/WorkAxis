# WorkAxis Backend API

Server-side contract for the Flutter client. Region everywhere: `asia-south1`.
Status of this document: describes the code in `functions/`, `functions/db/`
and `firestore.rules` as written. Relational data lives in plain PostgreSQL and
is reached only from Cloud Functions (the app calls the single `dataOp`
callable); Firebase Data Connect is no longer used. Firestore rules and pure
function logic are unit-tested, and SQL-facing code is tested against an
in-memory `FakeDb`. The deployment checklist (section 5) targets the separate
Firebase project `workaxis-app`.

## 1. Identity model

| Concern | Authority | Projection |
|---|---|---|
| Membership, role, status, branch assignments | SQL `OrganizationMember` / `UserBranchAssignment` | - |
| Sign-in credential | Firebase Auth | - |
| Authorization claims | SQL | Auth custom claims (written only by functions) |
| Profile for client reads | SQL | Firestore `users/{uid}` (written only by functions) |
| Login alias lookup | SQL (username/email/phone) | Firestore `user_aliases/*` (written only by functions) |

`OrganizationMember.authUid` is the Firebase uid (unique). It is nullable only
so seed rows can exist before an Auth identity does. Platform roles have
`organization = null`.

### Custom claims

```json
{ "role": "orgAdmin", "organizationId": "org-1", "branchIds": ["b1","b2"], "status": "active" }
```

- `role`: `platformOwner | platformAdmin | orgAdmin | branchManager | employee`
- `organizationId`: absent for platform roles
- `branchIds`: active assigned branches (empty for org-wide roles)
- `status`: `active | suspended`. Effective status is `suspended` if the member
  or its organization is suspended, or its organization has no usable license
  (see License enforcement). Every `dataOp` operation and Firestore
  rule requires `status == 'active'`.

Claims change only through functions. After a role/branch/status change the
function revokes refresh tokens, so the client must call
`getIdToken(true)` / re-authenticate when it sees `permission-denied` or
`unauthenticated`. Functions never trust claims: they re-read the caller from
SQL (`resolveActor`), so a stale token cannot act after suspension.

### Alias normalization (`user_aliases/{key}` = `{ userId, email }`)

- username: trim + lowercase; 3-50 of `[a-z0-9._-]`, must contain a letter.
- email: trim + lowercase.
- phone: `+` followed by 7-15 digits (spaces, dashes, brackets stripped).
  Country code required; `9876543210` is rejected.
- No username can contain `@` or look like a phone, so keys never collide
  across kinds.
- If no email is supplied, the account's login email (Auth + SQL `email`) is
  the synthetic `<username>@login.workaxis.invalid`. The UI should not display
  addresses ending in `.invalid`.

## 2. Callable functions

All are `onCall` v2 in `asia-south1`. Set `ENFORCE_APP_CHECK=true` in the
functions environment (`functions/.env.<project>`) to require App Check on
every callable (default `false` so development works without it; enable it
before production once App Check is registered in the app).
Errors are `HttpsError` codes; internal details are never returned:
`unauthenticated`, `permission-denied`, `invalid-argument`, `not-found`,
`already-exists`, `failed-precondition`, `aborted`, `resource-exhausted`,
`internal`.

| Callable | Request | Response | Who |
|---|---|---|---|
| `provisionUser` | `{requestId, fullName, username, email?, phone?, password, role, organizationId?, branchIds?, weeklyDaysOff?}` | `{uid, memberId, username, loginEmail}` | see matrix |
| `updateUserAccount` | `{targetUid, fullName?, email?, phone? (null clears), role?, branchIds?}` | `{uid}` | see matrix |
| `resetUserPassword` | `{targetUid, newPassword}` | `{uid}` | see matrix |
| `setUserStatus` | `{targetUid, status: 'active'\|'suspended'}` | `{uid, status}` | see matrix; refuses to suspend an organization's only active administrator |
| `deletePlatformAdministrator` | `{targetUid}` | `{uid, deleted}` | Platform Owner only; not self; platform administrators only |
| `deleteOrganizationAdmin` | `{targetUid}` | `{uid, deleted}` | Platform staff or an Organization Admin deleting a peer in the same organization; refused for self or the organization's only active administrator |
| `deleteOrganizationMember` | `{targetUid}` | `{uid, deleted}` | Employees and branch managers; by their organization admin or branch manager; refused while the account has returns, leave, or attendance |
| `setOrganizationStatus` | `{organizationId, status}` | `{organizationId, status, membersUpdated, membersFailed}` | platform roles |
| `resolveLoginIdentifier` | `{identifier}` | `{email}` | unauthenticated |
| `getAttendanceSelfiePolicy` | `{}` | `{requireAttendanceSelfie, requireGeolocation, allowBreaks, defaultGeofenceRadiusMeters}` | Employee |
| `recordAttendancePunch` | `{kind: 'checkIn'\|'checkOut'\|'breakStart'\|'breakEnd', branchId, requestId?, latitude?, longitude?, accuracyMeters?, selfiePath?}` | `{entryId, kind, recordedAt, workDate, distanceMeters, entry}` | Eligible Employee or Branch Manager |
| `createKioskPairingToken` | `{branchId}` | `{token, expiresAt, branchId}` | Org Admin of the org, Branch Manager of the branch |

#### Optional employee profile fields: omit vs null

`updateUserAccount` treats the optional profile fields (`aadhaarNumber`, `aadhaarPhotoUrl`, `dateOfBirth`, `gender`, `address`, `profilePhotoUrl`, `designation`, `joiningDate`, `relievingDate`, `salary`, `assetDetails`, `documents`, `familyMembers`) as a patch:

- key **omitted** (or an empty string): unchanged;
- explicit **`null`**: clear the stored value (`FieldValue.delete()`; `salary`, `aadhaarNumber` and `aadhaarPhotoUrl` are removed from `employee_private/{uid}`, the rest from `users/{uid}`);
- a value: set it (validated as before).

`dailyWorkHours`, `shiftHours` and `employeeCode` can never be cleared (`null` is rejected with `invalid-argument`). Clearing an employment-control field counts as editing it, so `assertNoSelfEmploymentEdit` denies it on one's own account. The client sends `null` only for a field the user emptied whose stored value was known and non-empty; private values outside a Branch Manager's active branch scope remain unknown and are never cleared. `provisionUser` ignores `null`. It also rejects creating an `employee` without `aadhaarNumber`, `aadhaarPhotoUrl`, `designation`, `salary`, `dailyWorkHours` and `shiftHours` (same rule as `OrganizationMemberPolicy.requiredFields`). `weeklyDaysOff` is optional and defaults to an empty list; the legacy `weeklyDayOff` scalar is accepted for older clients. `documents` (up to 10 of `{type, name?, url}`; `type` is `pan`, `passport`, `drivingLicence`, `voterId`, `bankPassbook`, `educationCertificate` or `other`, `url` a Storage reference) and `familyMembers` (up to 20 of `{name, relationship, phone?}`) are optional on creation and always whole-list values: a list replaces the stored one and `null` clears it. Both live in `employee_private/{uid}` next to the Aadhaar fields, so they are readable only by the Org Admin, an assigned Branch Manager and the employee.

Authorization matrix (`functions/src/auth/authorization.ts`, unit-tested):

- Create: Platform Owner -> platformAdmin, orgAdmin (any org). Platform
  Admin -> orgAdmin (any org). Org Admin -> orgAdmin/branchManager/employee in
  own org. Branch Manager -> employee only for branches inside own
  `branchIds`. Nobody creates `platformOwner`. Employees create nobody.
- Manage (update / reset password / set status): Platform Owner -> platform
  admins and org admins. Platform Admin -> org admins. Org Admin -> any
  customer user in own org. Branch Manager -> employees sharing one of their
  branches; may only grant branches within own scope and never change roles.
  Nobody manages the Platform Owner. No self role/branch/status changes.
- Branch and org targets are validated against SQL: branches must belong to
  the organization and be active; the organization must be active.
- Passwords: 8-128 chars. Set as given; no forced change.

Details:

- `resolveLoginIdentifier`: unknown identifiers return `unauthenticated`
  "Invalid username or password." (same text the client shows for a wrong
  password). Rate limited to 30 lookups per IP per 15 minutes
  (`resource-exhausted`). Because a successful lookup returns the email, this
  is not enumeration-proof on its own; App Check plus rate limiting are the
  mitigations.
- `recordAttendancePunch`: Employee self-service punches and Branch Manager
  self-service punches when `requireBranchManagerAttendance` is enabled. The
  server stamps time in `Asia/Kolkata` (`BUSINESS_TIMEZONE` in `config.ts`)
  and dates each session by its shift (see "Shift sessions, overtime and
  check-out corrections" below), so a night shift keeps the day it started.
  When `requireGeolocation` is not `false`, geofence validation uses branch
  coordinates and a positive branch radius from SQL, falling back to
  `organization_settings.geofenceRadiusMeters` (150 m if missing or invalid).
  It requires GPS accuracy <= 100 m (`MAX_GPS_ACCURACY_METERS`) and rejects
  branches with no (or 0,0) coordinates. When the setting is `false`, GPS fields
  are optional and geofence validation is skipped. `allowBreaks: false` rejects
  new break starts but still allows an employee to resume an already-open break.
  Each check-in creates a new `attendance_entries` document (several sessions
  per day are allowed, one open at a time) and the punch callable enforces the
  check-in/break/check-out state machine. The optional UUID `requestId` is
  stable across retries of a punch. A receipt written in the attendance
  transaction returns the committed entry and rejects reuse for a different kind.
  Entries gain `breaks: [{startAt, endAt?, startSelfiePath?, endSelfiePath?}]`
  and optional `checkInSelfiePath` / `checkOutSelfiePath`. When the
  organization's `requireAttendanceSelfie` setting is enabled, every
  self-service punch must include a recently uploaded selfie in the dedicated
  attachment bucket, under the user's own organization/branch path. The
  server checks ownership, image type, size and upload age before recording the
  storage reference. Missing `requireAttendanceSelfie`, `requireGeolocation`,
  and `allowBreaks` settings default to `true`; explicit `false` is respected.
  `getAttendanceSelfiePolicy` returns only the caller's attendance policy,
  `requireBranchManagerAttendance`, and organization default radius, not the
  rest of organization settings. The Branch Manager flag defaults to false;
  selfie, GPS, and break settings retain their existing defaults. The
  response distance is `null` when geolocation is disabled. Status is
  `present` at check-in (lateness is not computed yet).
- `createKioskPairingToken`: 256-bit random token, 10-minute expiry, only the
  SHA-256 is stored in `kiosk_pairing_tokens/{hash}`. Redemption by the kiosk
  device is not implemented yet.
- `setOrganizationStatus` replaces status changes through `UpdateOrganization`
  (which now rejects `status`), because suspension must also push
  `status: suspended` claims, disable sign-in and revoke sessions for every
  member.

### provisionUser: consistency and idempotency

Auth, SQL and Firestore cannot be updated atomically. Strategy:

1. Authorize (SQL-resolved actor + matrix) and validate scope. No writes yet.
2. Claim the ledger entry `provision_requests/{callerUid}_{requestId}` in a
   transaction. `done` returns the stored result (idempotent replay). A fresh
   `pending` entry returns `aborted`. `failed` or a stale `pending` (>120 s)
   is retried reusing the pre-generated `uid`.
3. Reserve alias docs in a Firestore transaction (create-only; a key owned by
   another uid raises `already-exists`). This is the uniqueness gate.
4. Insert SQL member + assignments in one SQL transaction with
   `authUid = uid` (SQL unique constraints on username, email, phone are the
   second gate).
5. Create the Auth user with the pre-generated uid (or update it on retry).
6. Set custom claims.
7. Write `users/{uid}` and mark the ledger `done`.

Every step is idempotent for the same uid. On any failure the function
compensates best-effort in reverse (delete Auth user, delete SQL member and
assignments, release only aliases owned by that uid), marks the ledger
`failed`, and rethrows. If compensation itself fails it is logged and the
ledger stays `failed`; a retry with the same `requestId` resumes cleanly
because steps 3-7 are upserts. Clients must generate one `requestId`
(8-100 chars, e.g. a UUID) per user-initiated create and reuse it on retry.

### Bootstrapping the first Platform Owner

No function can create a `platformOwner`. Once, using the Admin SDK or the
console with a trusted credential: create the Auth user; insert the SQL
member (`role: "platformOwner"`, no organization, `authUid` = uid) directly
in SQL; set claims `{role: "platformOwner", branchIds: [], status:
"active"}`; write `users/{uid}` = `{role: "platformOwner", status: "active",
branchIds: [], activeBranchIds: []}` (the rules deny any caller without it)
and aliases `user_aliases/{username}` =
`{userId, email}`. Seed members (`functions/db/seed/seed_data.sql`) have
`auth_uid = NULL` and cannot call any function until linked.

## 3. dataOp operations

One callable, `dataOp` (region `asia-south1`): request `{ op, vars }`, response
`{ data }`. Implementations: `functions/src/data/ops/*.ts`, registered in
`functions/src/data/registry.ts`. The caller is resolved from SQL on every call
(role, organization, active branches, status) and each operation authorizes
itself. Unset optional variables must be omitted (not sent as null). Identity
writes (members, assignments, role, status) and branch saves have no `dataOp`
operation: use the callables. Name filters are case-insensitive (`ILIKE`).
Platform = platformOwner or platformAdmin; Org Admin = own organization only;
Branch Manager (BM) = assigned branches only. Paged operations take
`limit`/`offset` and also return `total`. Returns are ordered by business
return date (newest first); leave requests pending first, then by start date.
The app never walks every page of these lists: screens load one page at a time
("Load more") and take KPI and filter totals from the count operations.

**Retry-safe creates.** `SubmitReturn`, `SubmitReturnBatch`,
`SubmitLeaveRequest`, and `CreateOffSiteWorkAssignment` accept an optional
`requestId` (8–100 characters). The server stores
`sha256(callerUid:organizationId:requestId)` and a hash of the validated
payload on the created row(s) (`012_idempotent_creates.sql`). A repeat call
with the same `requestId` and details returns the original result without
writing; the same `requestId` with different details fails with
`already-exists`. Concurrent duplicates race on a partial unique index and the
loser replays the winner. The app (`IdempotentCreates`) keeps one `requestId`
per distinct create until a call succeeds. Calls without a `requestId` behave
as before.

### Organizations (`ops/organizations.ts`)

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListOrganizations` | Platform | none | `organizations` |
| `ListOrganizationsPaged` | Platform | `nameContains` (matches name or code), `status`, `limit`, `offset` | `organizations` (each with `branchCount`, `memberCount`), `total` |
| `GetOrganizationById` | Platform; members of that organization | `id` | `organization` (includes `planId`, `planName`) |
| `GetOrganizationStats` | Platform; Org Admin | `orgId` | `branchCount`, `memberCount` |
| `GetPlatformStats` | Platform | none | `organizationsByStatus`, `platformAdminCount` |
| `CreateOrganization` | Platform | `name`, `code`, optional profile fields, `status`, `id` | `organization_insert` |
| `UpdateOrganization` | Platform (status cannot be changed; use `setOrganizationStatus`) | `id`, profile fields | `organization_update` |

### Branches (`ops/branches.ts`)

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListBranchesByOrg` | Platform; Org Admin | `orgId` | `branches` |
| `GetBranchById` | Platform; Org Admin of its org; BM/Employee assigned to it | `id` | `branch` |
| `ListMyBranchAssignments` | Any signed-in member (own active branches) | none | `userBranchAssignments` |

### Members (`ops/members.ts`)

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `GetMyMember` | Any signed-in member (own record) | none | `organizationMembers` |
| `GetMyAccess` | Any signed-in member (own record and scoped branches) | none | `{memberData, branchData}` |
| `GetDirectoryProfiles` | Org Admin or Branch Manager within branch scope | `{orgId, branchId?, uids}` | `profiles` with display photo and designation |
| `ListMembersByOrg` | Platform; Org Admin | `orgId` | `organizationMembers` |
| `ListMembersByOrgPaged` | Platform; Org Admin | `orgId`, `nameContains`, `status`, `role` | `organizationMembers`, `total` |
| `ListMembersByBranchPaged` | Org Admin of its org; BM assigned (platform excluded) | `branchId`, `nameContains`, `status` | `userBranchAssignments`, `total` |
| `GetMemberById` | Self; Platform; Org Admin of its org; BM sharing a branch | `id` | `organizationMember` |
| `ListPlatformMembersPaged` | Platform | `nameContains`, `status` | `organizationMembers`, `total` |

`GetMyMember` includes the member's organization summary (`id`, `name`, `code`, `status`, and `logoUrl`) when the member belongs to a customer organization.

### Returns (`ops/returns.ts`)

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListReturnsByBranch` | Org Admin of its org; BM assigned (latest 200) | `branchId` | `returnRecords` |
| `ListReturnsByBranchPaged` | Org Admin; BM assigned | `branchId`, `limit`, `offset`, optional `status`, `query`, `submitter` (`mine` / `others`: the caller's own submissions or everyone else's) | `returnRecords`, `total` |
| `ListReturnsByOrgPaged` | Platform; Org Admin | `orgId`, `limit`, `offset`, optional `branchId`, `status`, `query` | `returnRecords`, `total` |
| `ListMyReturns` | Any signed-in member (own submissions) | `limit`, `offset`, optional `status`, `query` | `returnRecords`, `total` |
| `GetReturnStatusCounts` | Same scopes as the lists | `scope` (`mine`; `branch` + `branchId`, optional `submitter`; `organization` + `orgId`, optional `branchId`) | `counts` = `{pending, approved, rejected}` (ignores status and search) |
| `GetReturnById` | Its submitter; Org Admin of its org; BM assigned to its branch | `id` | `returnRecord` (with `branch`), or null when out of scope |
| `SubmitReturn` | Employee, BM (own active branch) | `branchId`, `productTitle`, `quantity`, `unit`, `invoiceNumber`, `returnReason`, optional `billNumber`, `returnDate` (`YYYY-MM-DD` business date, not after today in Asia/Kolkata; defaults to today), `unitPrice` (INR per unit, ≥ 0), `billImageUrl`, `remarks` | `returnRecord_insert` |
| `SubmitReturnBatch` | Employee, BM (own active branch) | `branchId`, `invoiceNumber`, optional `billNumber`, `returnDate`, `billImageUrl`, and `items` (1–50 of `productTitle`, `quantity`, `unit`, `returnReason`, optional `unitPrice`, `remarks`). All lines are saved in one transaction, or none. | `returnRecord_inserts` (ids in line order) |
| `CreateReturnRecord` | Employee, BM (legacy; client-supplied id) | `id`, `orgId`, `branchId`, `employeeId`, `customerName`, `amount`, `invoiceNumber`, `returnReason` | `returnRecord_insert` |
| `UpdateReturnRecord` | Employee or BM who filed it; pending only | `id`, `productTitle`, `quantity`, `unit`, `invoiceNumber`, `returnReason`, `unitPrice` (omitted clears it), `billImageUrl`, `remarks` | `returnRecord_update` |
| `UpdateReturnRecordReview` | Org Admin of its org; another BM assigned to the branch (pending only) | `id`, `status` (approved/rejected), `reviewerNotes` | `returnRecord_update` |
| `UpdateReturnRecordStatus` | Same as review (legacy, no notes) | `id`, `status` | `returnRecord_update` |

Submitter and reviewer identity, organization and timestamps are stamped server-side.
Branch Managers cannot review returns they submitted themselves; an Organization Admin or another Branch Manager assigned to that branch must review them.
The submitter can edit their own return only while it is pending; approved and rejected returns are immutable.

### Leaves (`ops/leaves.ts`)

Apply `functions/db/migrations/005_leave_requests.sql` before deploying the leave
screen and operations. PostgreSQL is authoritative for leave requests.

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListMyLeaveRequests` | Employee or Branch Manager | `limit`, `offset`, optional `status` | `leaveRequests`, `total` |
| `ListOrganizationLeaveRequestsPaged` | Organization Admin of its organization | `limit`, `offset`, optional `branchId`, `status` | `leaveRequests`, `total` |
| `ListEmployeeLeaveRequestsByBranchPaged` | Branch Manager assigned to the active branch | `branchId`, `limit`, `offset`, optional `status` | `leaveRequests`, `total` |
| `GetLeaveStatusCounts` | Same scopes as the lists | `scope` (`mine`; `branchEmployees` + `branchId`; `organization`, optional `branchId`) | `counts` = `{pending, approved, rejected}` |
| `SubmitLeaveRequest` | Employee or Branch Manager for an active assigned branch | `branchId`, `leaveTypeId`, `startDate`, `endDate`, `reason`; Branch Manager also sends `activeBranchId` | `leaveRequest` |
| `UpdateMyPendingLeaveRequest` | Applicant, while request is pending | `id`, `leaveTypeId`, `startDate`, `endDate`, `reason`; Branch Manager also sends `activeBranchId` | `leaveRequest` |
| `ReviewLeaveRequest` | Organization Admin in its organization; Branch Manager for an employee in the active assigned branch | `id`, `status` (`approved`/`rejected`), optional `reviewerNotes`; Branch Manager also sends `activeBranchId` | `leaveRequest` |

The server derives applicant/reviewer identity and organization. Branch Managers
cannot review a Branch Manager's request; only an Organization Admin can.
Applicants can edit only pending requests. The SQL trigger prevents any update
to an approved request, including changes to its review details.

### Dashboards (`ops/dashboards.ts`)

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `GetOrganizationDashboardCounts` | Platform; Org Admin | `orgId` | `branchesByStatus`, `membersByRole`, `scheduledEmployeeCount`, `returnsByStatus` |
| `GetReturnCountsByBranch` | Platform; Org Admin | `orgId`, optional `from`, `to` | `returnRecords`, `returnsByReason` |
| `GetBranchStats` | Org Admin of its org; BM assigned | `branchId`, optional `from`, `to` | `memberCount`, `scheduledMemberCount`, `returnsByStatus`, `returnsByReason` |

`from` is inclusive and `to` exclusive (business-timezone period).
The scheduled counts use the effective schedule for today's Asia/Kolkata date
and exclude active employees whose recurring weekly days off include today.
Employees without schedule history use the existing-employee Sunday fallback.

### License plans (`ops/licensePlans.ts`)

Platform-only catalogue of license plans (`license_plan`, migration
`db/migrations/003_license_plans.sql`). Plans carry no prices and no colours.
Plan codes are generated by the server (`PLN-<12 hex>-<NAME>`, regenerated on
a collision). Levels are unique and plan names are unique regardless of case.
Deactivating a plan is a status change. A plan referenced by any license or
history row cannot be deleted.

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListLicensePlans` | Platform | optional `status` (`active` or `inactive`), optional `query` (name or plan code contains, case-insensitive) | `licensePlans` (by level: `id, planCode, name, description, level, maxStores, maxUsers, status, assignedOrganizations`), `summary` (`totalPlans, activePlans, inactivePlans, assignedOrganizations`; platform-wide, ignores the filters) |
| `CreateLicensePlan` | Platform | `name` (2 to 60 characters), `level`, `maxStores`, `maxUsers` (integers 1 to 1000000), `status` (`active` or `inactive`), optional `description` (max 200) | `licensePlan_insert` (`{id, planCode}`) |
| `UpdateLicensePlan` | Platform | `id`, `name`, `level`, `maxStores`, `maxUsers`, optional `description` (omit to keep it, empty to clear it) | `licensePlan_update` (`{id}`, or `null` when the plan does not exist) |
| `ChangeLicensePlanStatus` | Platform | `id`, `status` (`active` or `inactive`) | `licensePlan_update` (`{id, status}`, or `null`) |
| `DeleteLicensePlan` | Platform | `id` | `licensePlan_delete` (`{id}`, or `null`); `failed-precondition` with "This plan is referenced by existing licenses or history and cannot be deleted. Deactivate it instead." |

Duplicates are `already-exists` ("A license plan with this level already exists."
or "A license plan with this name already exists."). Validation errors are
`invalid-argument`.

### Organization licenses (`ops/organizationLicenses.ts`)

Each organization has at most one license (`organization_license`): a plan, a
start and expiry date (`YYYY-MM-DD`, expiry after start), a one-time
`negotiatedPrice` and a yearly `maintenancePrice` (INR, 0 to 1e12). Platform
only. Every change writes one `license_history` row holding the dates and prices
in force at that time. The status is derived on the server from the
Asia/Kolkata calendar day: `not_assigned`, `not_yet_active`, `active`,
`expiring_soon` (expiry within 30 days, inclusive) or `expired`.

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `GetOrganizationLicense` | Platform | `organizationId` | `organizationLicense` (`null` when none; otherwise `id, organizationId, planId, startDate, expiryDate, negotiatedPrice, maintenancePrice, status, plan`) |
| `GetOrganizationLicenseHistory` | Platform | `organizationId` | `licenseHistory`, newest first (`id, eventType, eventAt, planId, planCode, planName, planLevel, maxStores, maxUsers, startDate, expiryDate, negotiatedPrice, maintenancePrice`; plan fields come from the live plan row) |
| `AssignOrganizationLicense` | Platform | `organizationId`, `planId`, `startDate`, `expiryDate`, `negotiatedPrice`, `maintenancePrice` | `organizationLicense_insert` (`{id}`). Writes `assigned`. Refused: `already-exists` "This organization already has a license."; `failed-precondition` "Select an active license plan." |
| `ChangeOrganizationLicensePlan` | Platform | `organizationId`, `targetPlanId`, `negotiatedPrice`, `maintenancePrice` | `organizationLicense_update` (`{id}`). Dates are unchanged. Writes `plan_changed`. The target must be active with a level strictly above the current plan, otherwise `failed-precondition` "Only a higher-level active plan can be selected." |
| `ModifyOrganizationCommercialTerms` | Platform | `organizationId`, `negotiatedPrice`, `maintenancePrice` | `organizationLicense_update` (`{id}`). Unchanged prices write nothing. Otherwise writes `commercial_terms_modified`. |
| `RenewOrganizationLicense` | Platform | `organizationId`, `planId`, `newStartDate`, `newExpiryDate`, `negotiatedPrice`, `maintenancePrice` | `organizationLicense_update` (`{id}`). The new start must be after the current expiry and the new expiry after the new start (`invalid-argument`). The plan must be active. If the current term is usable today and the new start is the day after its expiry, the current start is kept and only the expiry moves; otherwise the new start is stored. Writes `renewed`. |

Changing, modifying or renewing an organization without a license is
`failed-precondition` "This organization does not have a license."

### License enforcement

- A license is **usable** when its plan is `active` and today (Asia/Kolkata, read
  in SQL) falls within `startDate..expiryDate` inclusive. An expiring-soon license
  remains usable.
- **Sign-in and data access.** `resolveActor` (used by `dataOp` and every
  callable) denies a non-platform member whose organization has no usable
  license, exactly as for a suspended organization. `effectiveStatus` reports the
  same member as `suspended`, so claims, the Auth disabled flag and the
  `users/{uid}` projection agree. Platform roles are not affected.
- **Stores.** `saveBranch` refuses to create a store, or to make a suspended store
  active, when the organization has no usable license or its active store count
  already equals `maxStores`. Editing a store that stays active, or suspending
  one, is not checked.
- **Members.** Every path that adds an active member or sets one active refuses
  when there is no usable license or the active member count already equals
  `maxUsers`. This covers `provisionUser`, `setUserStatus` and any member update
  that sets `active`. Platform roles are never counted. The count covers every
  active organization member: Org Admins, Branch Managers and Employees.
- **Concurrency.** Each check runs inside the write transaction, after
  `SELECT ... FOR UPDATE` on the organization's `organization_license` row, so
  concurrent creations and activations cannot exceed the limit.
- **Messages** (`failed-precondition`):
  - "This organization does not have an active license plan. Assign an active license before adding or activating users."
  - "This organization has reached its plan limit of N active users. Deactivate an existing administrator or employee before adding or activating another user."
  - "This organization does not have an active license plan. Assign an active license before adding or activating stores."
  - "This organization has reached its plan limit of N active stores. Deactivate an existing store before adding or activating another store."

## 4. Firestore rules summary

**Live access gate.** An ID token keeps its claims for up to an hour, so a
suspension, role change or branch removal would otherwise reach the rules
late. Every Firestore and Storage rule helper therefore also reads the caller's
`users/{uid}` profile: its `status` must be `active`, its `role` and
`organizationId` must match the token, and branch access needs the branch in
both the token's `branchIds` and the profile's `activeBranchIds` (falling back
to `branchIds` on profiles written before that field existed). A caller with no
profile is denied, so the Platform Owner bootstrap must write `users/{uid}`.
`refreshProjection` writes the profile before claims and sign-in state, so the
change applies on the caller's next request. Each authorized request costs one
extra Firestore document read. Storage reads the profile with cross-service
rules: the first deploy of `storage.rules` asks to grant the Storage service
agent read access to Firestore, which must be accepted.

- `user_aliases`: no client access (`get, list, write: false`).
- `users/{uid}`: read own profile; platform roles read all; Org Admin reads
  own org; Branch Manager reads employees sharing a branch. No client writes.
  Never holds salary or Aadhaar data (see `employee_private`).
- `employee_private/{uid}` = `{ organizationId, salary?, aadhaarNumber?,
  aadhaarPhotoUrl?, updatedAt }`: sensitive HR data written only by trusted
  functions (`writeProfile` / `updateUserAccount`). `get` is allowed to the
  active Org Admin of that organization, the employee themself, and a Branch
  Manager when the employee's `users/{uid}` projection shares one of the
  manager's assigned branches in the same organization. Branch Managers see
  details in their active branch scope; platform roles are denied. `list` and
  every client write are denied. Existing `users/{uid}` docs are scrubbed of
  these keys the next time their profile is refreshed (no separate migration
  step).
- Employee IDs: SQL `organization_member.employee_code` is authoritative
  (unique per organization). `provisionUser` allocates `EMP-<n>` from
  `organization.employee_code_seq` in the member-insert transaction when none is
  supplied, and returns `employeeCode`; `users/{uid}.employeeCode` is a
  projection of it. Actors cannot change their own employment details
  (salary, designation, joining/relieving date, employee ID, work hours, shift,
  assets) through `updateUserAccount`.
- `attendance_entries`: read by platform roles (read-only), Org Admin (org),
  Branch Manager (`branchIds`), employee (own). Create only by managers for
  group check-ins (`source == 'manager-group'`, `checkInAt` and `createdAt ==
  request.time`, workDate within the last 7 days); employees never write.
  Review updates touch only `reviewStatus, reviewedBy, reviewedById,
  reviewedAt` with `reviewedAt == request.time` and `reviewedById == uid`.
- `group_attendance_batches`: managers in scope create with `createdAt ==
  request.time`; immutable.
- `organization_settings/{orgId}`: `get` by Org Admin of that org and platform
  roles; create/update only by the Org Admin of that org. Field whitelist
  (`organizationId == orgId`, `geofenceRadiusMeters` int 10-5000,
  `gracePeriodMinutes` int 0-120, booleans `allowBreaks`/`requireGeolocation`/
  `dailyDigest`/`returnAlerts`, optional `requireEmployeeAssetAcknowledgement`
  and `requireAttendanceSelfie` booleans, optional `operationsEmail`/
  `emergencyPhone` strings), `updatedBy == request.auth.uid`,
  `updatedAt == request.time`. No list, no delete.
- Attendance selfie objects use
  `organizations/{orgId}/attendance-selfies/{branchId}/{employeeUid}/{uuid}.{jpg|png}`.
  An employee can upload only to their own UID and assigned branch. Reads are
  limited to the organization's admins, Branch Managers assigned to that
  branch, and the employee whose UID is in the path; objects are immutable.
- `platform_settings/global`: `get` by platform roles; write only by
  `platformOwner` (`sessionTimeoutMinutes` int 5-1440, `maxLoginAttempts` int
  3-10, booleans `maintenanceMode`/`enforceStrongPasswords`, same audit
  checks). Any other document id is denied.
- `attendance_punches` is removed (default deny), as are
  `provision_requests`, `auth_rate_limits`, `kiosk_pairing_tokens`.
- Every helper requires `request.auth.token.status == 'active'`.
- Tests: `functions/test-rules/` (21 tests).
- Indexes (`firestore.indexes.json`): all current attendance queries are
  equality-only on `organizationId`, `workDateString`, `branchId`,
  `employeeId`, `status` (managers/dashboards/`AttendanceDayCounter`, duplicate
  check, employee home). Composite indexes cover org+day+branch, org+day+
  employee, org+day+status (late count), org+day+branch+status and
  org+day+branch+employee. `group_attendance_batches` is write-only from the
  client (no queries), so it needs none.

### Reports and returns notes

- The per-reason breakdown is a plain `GROUP BY return_reason` aggregate
  (`returnsByReason`). The
  client maps stored reasons to categories (unknown legacy values count as
  "Other") and the period to `[from, to)` in the business timezone
  (Asia/Kolkata), so `returnCountsCoverPeriod` is true.
- The report client resolves either a preset period or an inclusive custom
  calendar date range into `from`/`to` timestamps. `GetReturnCountsByBranch`
  and `GetBranchStats` filter `return_record.created_at` with `from <= created_at
  < to`; this covers the return totals and reason categories currently supplied
  by the production report backend.
- Employee attendance location: when `requireGeolocation` is enabled, the
  client obtains a GPS fix via `geolocator` (Android/iOS/web) and sends
  `latitude, longitude, accuracyMeters` to `recordAttendancePunch`; the server
  validates the geofence. When it is disabled, the client does not request a
  fix and the server accepts punches without geofence validation. Web requires
  HTTPS or localhost for geolocation.

## 5. Deployment steps

Topology: Firebase project `workaxis-app` (Auth, Firestore, Storage bucket
`workaxis-app-attachments`, Hosting site `workaxis-app`, Cloud Functions in
`asia-south1`, codebase `workaxis`) is separate from OmniRetail. Functions run
as `workaxis-sql@workaxis-app.iam.gserviceaccount.com` and reach the shared
Cloud SQL instance `omniretail-60c71:asia-south1:omniretail-sql` (PostgreSQL 18,
database `workaxis`) in the `omniretail-60c71` project. Per-project settings
are in `functions/.env.workaxis-app` (`DB_MODE`, `DB_NAME`, `DB_USER`,
`DB_INSTANCE_CONNECTION_NAME`, `RUNTIME_SERVICE_ACCOUNT`, `MAX_INSTANCES`).

1. `firebase use workaxis-app`. Enable Cloud Functions, Cloud Build, Artifact
   Registry, Cloud Run, Eventarc, Identity Platform / Auth, Firestore, Cloud
   Storage and App Check in `workaxis-app`, and the Cloud SQL Admin API in
   `omniretail-60c71` (the connector calls it).
2. Service account and cross-project grants:
   ```powershell
   gcloud iam service-accounts create workaxis-sql --project workaxis-app
   gcloud projects add-iam-policy-binding omniretail-60c71 `
     --member "serviceAccount:workaxis-sql@workaxis-app.iam.gserviceaccount.com" `
     --role roles/cloudsql.client
   gcloud projects add-iam-policy-binding omniretail-60c71 `
     --member "serviceAccount:workaxis-sql@workaxis-app.iam.gserviceaccount.com" `
     --role roles/cloudsql.instanceUser
   gcloud sql users create "workaxis-sql@workaxis-app.iam" `
     --instance omniretail-sql --project omniretail-60c71 `
     --type=cloud_iam_service_account
   ```
3. Schema and database grants. Run `functions/db/migrate.mjs` as an owner
   (see `functions/db/README.md`), then as the table owner:
   ```sql
   GRANT CONNECT ON DATABASE workaxis TO "workaxis-sql@workaxis-app.iam";
   GRANT USAGE ON SCHEMA public TO "workaxis-sql@workaxis-app.iam";
   GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public
     TO "workaxis-sql@workaxis-app.iam";
   ALTER DEFAULT PRIVILEGES IN SCHEMA public
     GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO "workaxis-sql@workaxis-app.iam";
   ```
   Migration `003_license_plans.sql` drops `commercial_agreement` and
   `license_event` only when both are empty, and stops otherwise. After it runs,
   every customer organization needs a license (`AssignOrganizationLicense`), or
   its members cannot sign in (see License enforcement).
4. Functions: `cd functions && npm ci && npm test`. Set `ENFORCE_APP_CHECK` as
   desired. Build the web app first: `flutter build web --release
   --dart-define=BACKEND_MODE=firebase`.
5. `firebase deploy --only firestore,storage,functions,hosting`. Deploy
   `firestore` (rules and indexes) together with functions so clients are never
   without the callables the rules assume; index builds can take minutes.
6. Bootstrap the Platform Owner (section 2), link seed members to Auth uids or
   re-create them through `provisionUser`. Sample data, if wanted, is
   `functions/db/seed/seed_data.sql`.

The instance is a shared `db-f1-micro`, so keep `DB_POOL_MAX` at 3 and
`MAX_INSTANCES` at 5. To run on a self-hosted PostgreSQL instead, see
`docs/architecture.md` section 21c.

## 6. Required Dart-layer changes

- Sign-in: call `resolveLoginIdentifier`, then Firebase Auth with the returned
  email; map any failure to "Invalid username or password."
- Member/platform-user create, edit, reset password, suspend: call the
  callables; stop writing `users`/`user_aliases` or members directly.
- Organization status: call `setOrganizationStatus`, not `UpdateOrganization`.
- Employee check-in/out/breaks: `recordAttendancePunch`; stop writing
  `attendance_entries`/`attendance_punches` from the client.
- Operations whose auth now needs claims (all of them) will fail with
  `permission-denied` for users without provisioned claims. Branch Managers
  must use `ListMembersByBranchPaged` (not `ListMembersByOrg`); Employees must
  use `ListMyReturns`; `CreateOrganizationMember` is gone for clients;
  review/submit operations no longer accept reviewer/submitter identity.

## Trusted group attendance and branch saves

`recordGroupAttendance` accepts `{ requestId, branchId, workDate: "YYYY-MM-DD", checkInAt: ISO-with-timezone, employeeIds, status: "present"|"late", shiftName, note? }` and returns `{ entryIds, entries }`. Only an active Org Admin of the branch organization or its assigned Branch Manager may call it. Each batch accepts up to 200 active employees assigned to the branch. The session records and batch fingerprint commit together. Replaying an identical request returns the recorded batch. Client attendance and audit creates are denied.

`saveBranch` accepts branch fields plus `managerIds`; creates also require a stable `requestId`. The authenticated Org Admin's organization is derived server-side. Coordinates may both be null to clear them. Branch fields and manager assignments commit in a SQL transaction with precondition checks; generated creation keys/fingerprints make lost-response retries safe. Response: `{ id, code, projectionPending }`. Direct Add/Create/UpdateBranch mutations are closed to clients. A pending projection is retried by the identity reconciliation worker.

`updateUserAccount` accepts `email: null` to clear a real email alias, matching phone clearing. SQL member/assignment edits are atomic; Auth/alias compensation and durable identity jobs handle cross-store failures. Identity jobs and leases are server-only, contain no passwords, and serialize edits/retries for each UID. `reconcileIdentitySync` runs every minute with delayed first attempt and retry backoff.

## Employee assets

Apply `functions/db/migrations/004_employee_assets.sql` and
`functions/db/migrations/006_asset_acknowledgement.sql` and
`functions/db/migrations/007_asset_assignment_details.sql` before deploying
the asset screen and data operations. Assets are stored in PostgreSQL and
linked to one organization, branch, and employee membership. Asset tags are
unique within an organization.

- `ListMyEmployeeAssets` resolves the signed-in Employee's membership from the
  authenticated UID and returns only that employee's assets.
- `ListOrganizationEmployeeAssets` is limited to the signed-in Organization
  Admin's organization.
- `ListBranchEmployeeAssets` requires a Branch Manager's assigned active branch
  and returns assets for employees currently assigned to that outlet.
- The three asset lists take `limit`, `offset` and an optional `query` (asset
  name, category, tag, serial number, holder or branch) and return `total`.
  Without `limit` they return at most 500 rows (older clients only).
- `SaveEmployeeAsset` and `DeleteEmployeeAsset` allow Organization Admins in
  their organization and Branch Managers only for employees and assets within
  the selected outlet. Employee accounts are read-only.
- The Organization Admin-controlled `requireEmployeeAssetAcknowledgement`
  setting lives in `organization_settings/{orgId}` in Firestore. When it is on,
  `SaveEmployeeAsset` creates a pending receipt acknowledgment. The server
  ignores any acknowledgment fields supplied by a client. The setting is read
  when an asset is first assigned, reassigned to another employee/branch, or
  reissued after being marked returned; existing assignments are not changed
  when the setting is toggled.
- `AcknowledgeMyEmployeeAsset` accepts `{ assetId }` from the assigned Employee
  only and returns `{ employeeAsset }`. The server derives the employee from the
  authenticated UID, stamps the acknowledgment time, UID, and employee name in
  PostgreSQL, and makes repeat acknowledgments idempotent. Employees cannot
  acknowledge an asset assigned to another user, and managers cannot
  acknowledge on an employee's behalf.
- Assignment writes snapshot the manager's UID and name plus the server
  assignment time. Reassigning or reissuing an asset refreshes this snapshot;
  ordinary metadata edits preserve it. Asset responses also include the
  acknowledgment UID, employee name, and time, along with the asset's existing
  serial number and notes. Older assignments have no reliable assignment audit
  data, so their assigner and time remain null. Existing acknowledgment names
  are backfilled only when the recorded UID matches the current employee.

## Off-site work

Apply `functions/db/migrations/008_off_site_work.sql` and
`functions/db/migrations/009_off_site_work_destination_coordinates.sql` before
deploying the off-site work data operations. Assignment metadata and immutable milestone
events are authoritative in PostgreSQL. The feature is separate from attendance:
the operations do not apply an attendance geofence, and an ordinary assignment
neither reads nor updates attendance (the employee stays checked in while
working and checks out at the branch). The one exception is an assignment
created with `finishWithoutReturn`, described below.

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListOffSiteWorkAssignments` | Employee (own); Org Admin (own org); Branch Manager (active assigned branch) | `limit`, `offset`; Branch Manager must send `activeBranchId`; Org Admin may filter with `branchId` | `offSiteWorkAssignments`, `total` |
| `GetOffSiteWorkAssignment` | Employee (own); Org Admin (own org); Branch Manager (active assigned branch) | `id`; Branch Manager must send `activeBranchId` | `offSiteWorkAssignment` including `events` |
| `CreateOffSiteWorkAssignment` | Org Admin (own org); Branch Manager (active assigned branch) | `branchId`, `employeeMemberId` (target member), `title`, `destination`; new clients include `destinationLatitude` and `destinationLongitude` selected on the map. Branch Manager must send `activeBranchId`; optional `instructions`, `dueAt` (ISO-8601), `reference`, `requiredEvidenceDescription` | `offSiteWorkAssignment` (including destination coordinates when provided, with initial `assigned` event) |
| `DeleteOffSiteWorkAssignment` | Org Admin (own org); Branch Manager (active assigned branch) | `id`; Branch Manager must send `activeBranchId` | `{ deleted: true }`; only an unstarted assignment can be removed |
| `RecordOffSiteWorkMilestone` | Employee or Branch Manager assigned to the work | `id`, `eventType` (`started`, `arrived`, `completed`, `unable_to_complete`, `returned_to_branch`), `latitude`, `longitude`, `accuracyMeters`; Branch Manager must send `activeBranchId`; optional `note`, `evidenceReferences` | `offSiteWorkAssignment` with updated status and event history |

Organization Admins may assign work to active Employees or Branch Managers
assigned to the selected branch. Branch Managers may assign only to Employees
in their active branch. Only the assigned person can record milestones.

The server permits only `assigned → started → arrived → completed` or
`unable_to_complete → returned_to_branch`. Each milestone needs a valid GPS fix;
the server timestamps the event. Failure requires a reason. If an assignment
specifies completion evidence, completion needs a note/reference or at least one
photo. Up to five JPEG/PNG evidence objects (each under 5 MB) are accepted.
Photo references must point to objects under
`organizations/{orgId}/off-site-work-evidence/{branchId}/{employeeUid}/{assignmentId}/`
and are checked against the assignment before being persisted. The assigned
Branch Manager may upload evidence to their own path. Assignment
creation stores an `assigned` event without a location. No operation records
route locations.

**Finish without returning.** `CreateOffSiteWorkAssignment` accepts an optional
boolean `finishWithoutReturn` (default false; migration
`015_off_site_finish_without_return.sql` adds the column). For such an
assignment the employee checks out at the workplace first, then does the work,
and the time from `started` to `completed` (or `unable_to_complete`) is added
to attendance as working hours. Check-out is unchanged and still checks the
branch geofence. The rules:

- `started` is refused unless the employee has no open session and has a
  closed session at the assignment's branch from the last day or two (the
  session is stored as `attendance_source_entry_id`), and no other flagged
  assignment in progress.
- `returned_to_branch` is rejected: no return is needed.
- Checking in (self-service or manager group attendance) is refused while a
  flagged assignment is `in_progress` or `arrived`.
- On `completed` / `unable_to_complete` the server writes an
  `attendance_entries/offsite_{assignmentId}` document: a closed session from
  the start to the finish event with `source: "off-site-work"`, on the shift
  date and schedule of the session the employee checked out of, so payroll
  counts the hours; time inside an accepted overtime window counts as
  overtime and other time beyond the schedule is shown as unpaid extra time
  (see "Overtime requests"). The document id comes from the
  assignment, so a retry never duplicates it.
- Attendance is in Firestore and the assignment in SQL, so the entry is
  written after the milestone commits. If that fails, the assignment keeps its
  new status with `attendanceEntryId` null and the 15-minute
  `sweepAttendanceSessions` job writes the entry (up to 14 days back).
- Assignment responses include `finishWithoutReturn`, `attendanceEntryId` and,
  in detail responses once the entry exists, `countedHours`.

New clients choose a destination on the map and send both WGS84 coordinates.
The server validates and stores the pair. Older clients may omit both fields;
the detail page can still open Directions using the saved destination text.

Organization deletion includes the new table in its ordered SQL cleanup.
Branch/member deletion blockers preserve assignments with history. Deploy the
database migration before the functions that reference these tables; this
feature has not been deployed or migrated by local implementation work.

Run the SQL-facing tests locally (they use an in-memory `FakeDb`, no database
or emulator needed) from the repository root:

```powershell
npm --prefix functions test
```

## Employee workforce history and monthly payroll

Apply `functions/db/migrations/010_employee_workforce_history.sql` before
deploying the operations below. Schedule and salary history are authoritative
in PostgreSQL. Effective ranges use `effective_from` inclusive and
`effective_to` exclusive; queries select records by employee and date with the
history indexes rather than scanning the table.

| Operation | Who may call | Key vars | Response |
| --- | --- | --- | --- |
| `GetEmployeeWorkforceHistory` | Employee (self); Org Admin (own org); Branch Manager (self or employee in active assigned branch) | `memberId` for another member; Branch Manager supplies `activeBranchId` | `{ member, schedules, compensations }` |
| `SaveEmployeeSchedule` | Org Admin (own org); Branch Manager (employee assigned to active branch) | `memberId`, `effectiveFrom` (`YYYY-MM-DD`), `dailyWorkHours`, `shiftHours`, `weeklyDaysOff` (required; weekday values 0–6; empty means no weekly day off); Branch Manager supplies `activeBranchId` | `{ saved: true }` |
| `SaveEmployeeCompensation` | Org Admin (own org); Branch Manager (employee assigned to active branch) | `memberId`, `effectiveFrom` (`YYYY-MM-DD`), `monthlySalary`; Branch Manager supplies `activeBranchId` | `{ saved: true }` |
| `GetMonthlyPayroll` | Employee (self); Org Admin (own org); Branch Manager (self and employees in active assigned branch) | `month` (`YYYY-MM`); Branch Manager supplies `activeBranchId` | `{ month, basis, overtimeEnabled, paySlips }` |

`GetMonthlyPayroll` views: `self` (the caller), `employee` (one payslip;
Org Admins may pick employees and Branch Managers, a Branch Manager only
employees of the active branch), `branchSummary` (Branch Manager: the
branch's employees) and `organizationSummary` (Org Admin: employees and
Branch Managers, split evenly across each person's active branches).

Schedule and salary changes are separate operations and cannot be backdated.
`weeklyDaysOff` replaced the single `weeklyDayOff` field: schedule history
returns only `weeklyDaysOff`, and `SaveEmployeeSchedule`, `provisionUser` and
`updateUserAccount` reject `weeklyDayOff` with an "update the app" message, so
an older app build cannot save the wrong days off. `provisionUser` treats an
omitted `weeklyDaysOff` as no day off. Migration 014 copied each existing
single day off into the list and dropped the `weekly_day_off` column.
Schedule writes include the recurring weekly days off. New employees receive
initial schedule and salary history during provisioning. The legacy Firestore
backfill operation was removed after verifying that the Cloud SQL organization
table was empty on 22 November 2026.

Self-service attendance entries remain in Firestore. Each session is a
separate `attendance_entries` document. The trusted punch and group
attendance callables maintain one `attendance_session_state/{uid}` document
per employee while a session is open (whatever its date), check out against
the branch recorded for that session, and allow a later session at another
assigned branch. A check-in on a weekly day off is refused unless it falls
inside a shift that started the day before. Attendance reads remain limited by
the existing repository queries: Organization Admins see their organization,
Branch Managers see the active assigned branch, and Employees see only their
own records.

Organization pay settings are stored in
`organization_settings/{organizationId}` as `payCalculationBasis` (`hours` or
`workdays`) and `overtimeEnabled` (boolean). Missing values mean hours-based
pay and overtime off. Payroll reads effective schedule, compensation,
attendance, and approved leave for the requested Asia/Kolkata calendar month.
Hours-based pay caps regular payable hours at the scheduled daily duration;
workday mode counts at most one full scheduled day for a valid punch. Every
calculation works out both: `dayBasedPay` (whole attended days, leave included)
and `hourBasedPay` (attended hours, leave included). `basePay` is whichever of
them the organization's basis selects, and `grossPay` is `basePay` plus the
approved overtime pay (approved hours at the hourly rate, `salary / scheduled
hours`, whichever the basis). `payableWorkdays` and `payableHours` are both
filled in, and summaries carry the same two sums. Approved
leave within the leave type's allowance is paid as a full scheduled day; leave
beyond it is unpaid (see Leave policy below). Days before the joining date or
after the relieving date (from `users/{uid}`) still count when the monthly
salary is divided, but earn nothing, so a mid-month joiner or leaver is paid
only for their employed days. Daily hours above the schedule are reported as
`overtimeHours` (time beyond the schedule); only the part inside accepted
overtime windows (`approvedOvertimeHours`) is paid, separately at 1× the regular hourly rate,
and only when overtime is enabled. A session still open counts until now
(never past its expiry); a session closed as a missing check-out counts
nothing until its correction is approved. The operation returns gross
pay and the calculation breakdown. Individual PDF payslips and the monthly
XLSX report are generated in Flutter from this already scoped result; exports
do not call a separate backend operation.

Local tests cover the calculator, history operations, access checks, and
attendance session rules with `FakeDb`.

### Shift sessions, overtime and check-out corrections

Scheduled shift end, actual check-out and session expiry are separate.

- **Shift date.** A check-in belongs to the scheduled shift whose window,
  from `earlyCheckInMinutes` before its start until its scheduled end,
  contains it; the nearest start wins when windows overlap. A 9 PM to 5 AM
  shift started on Monday is Monday's attendance, including a late check-in
  after midnight. Outside every window the calendar date is used.
  `workDateString` holds the shift date. Shifts are parsed from the
  schedule's `shiftHours`; an end at or before the start crosses midnight.
- **Entry fields** written at check-in: `open`, `scheduledStartAt`,
  `scheduledEndAt`, `scheduledHours`, `checkoutReminderAt` (shift end +
  `checkoutReminderMinutes`), `checkoutOverdueAt` (shift end +
  `overtimeReviewMinutes`), `sessionExpiresAt` (check-in +
  `maxSessionHours`), `checkoutStatus: none`, `overtimeStatus: none`.
  Deadlines after the expiry are omitted; unscheduled sessions get only the
  expiry.
- **Reminder.** The app shows a check-out reminder after `checkoutReminderAt`
  and the sweep sends the same reminder as a push.
- **Overtime moves the end.** The session's scheduled end is the shift end
  extended through accepted overtime windows that run on from it (start at or
  before the end, repeatedly), so the reminder and overdue times follow the
  overtime's end. A check-in inside an accepted window (from
  `earlyCheckInMinutes` before it starts, also on a day off) is scheduled to
  that window instead. Overtime accepted after check-in is picked up by the
  sweep before it acts on a due reminder or overdue time
  (`extendDeadlinesForOvertime`). An overtime window after a gap leaves the
  shift's end alone: the employee checks out, then checks in again for it.
  Checking in again after a check-out was never blocked by the server; only an
  open session blocks it.
- **Push reminders.** Besides the check-out reminder, the sweep sends "your
  shift has started" (shift start, once per employee and shift date) and
  "time to check in for overtime" (accepted window start, once per request) to
  employees who have not checked in and, for shifts, are not on approved leave.
  Each is recorded once in `scheduled_reminders/{kind_uid_key}`; a start is
  announced up to 15 minutes late so a skipped run loses nothing.
- **Overdue.** `sweepAttendanceSessions` (every 5 minutes) sets
  `checkoutStatus: overdue` and `reviewStatus: needsReview` on sessions past
  `checkoutOverdueAt`. The session stays open: the employee may still be
  working. A later check-out is recorded as it happened and marked
  `checkoutStatus: late` with `needsReview`.
- **Limit exceeded.** Sessions are never closed automatically. Past
  `sessionExpiresAt` the sweep only flags the entry (`checkoutStatus:
  limitExceeded`, `status: incomplete`, `reviewStatus: needsReview`); the
  session stays open, so the employee still sees only Check Out. A check-out
  or break after the limit is refused by `recordAttendancePunch` with
  `failed-precondition` and `details: { reason: "sessionLimitExceeded" }`
  whether or not the sweep has run. The app then asks when they left and
  calls `CloseSessionWithCorrection`, which closes the session without
  writing a check-out (`open: false`, `checkoutStatus: missing`,
  `sessionClosure: { closedAt, closedBy: "employee", reason:
  "maxSessionExceeded" }`) and creates the correction in the same
  transaction; the employee can then check in. Payroll counts an open
  session only while it is within its limit; past it the day counts nothing
  until the correction is approved. (Entries closed by the earlier version
  carry `closedBy: "system"`.)
- **Overtime.** Overtime is agreed beforehand (see "Overtime requests"). At
  check-out each closed session of the shift date gets `approvedOvertimeHours`,
  the time it worked inside the employee's accepted windows (breaks excluded),
  with `overtimeStatus: approved` and `overtimeRequestIds` when positive, else
  `none`. `potentialOvertimeHours` is the hours worked beyond `scheduledHours`
  (less breaks), split across the sessions in check-in order; the part not
  covered by approved hours is extra time, shown to the employee and manager
  and not paid. The values are derived, so recomputing (for example after a
  corrected check-out) is idempotent.

| Operation | Who may call | Key vars | Response |
| --- | --- | --- | --- |
| `RequestCheckoutCorrection` | Employee, or Branch Manager for their own attendance | `entryId`, `checkOutAt` (ISO), `reason` (1-500) | `{ correction: { id, status: "pending" } }` |
| `CloseSessionWithCorrection` | Employee, or Branch Manager for their own attendance; only for the caller's open session past its limit | `checkOutAt` (ISO), `reason` (1-500) | `{ correction: { id, entryId, status: "pending" } }` |
| `ReviewCheckoutCorrection` | Org Admin (own org); Branch Manager (active branch); never one's own attendance | `id`, `decision` (`approve`\|`reject`), `note?`; Branch Manager supplies `activeBranchId` | `{ correction: { id, status }, overtime: { potentialOvertimeHours, overtimeStatus, approvedOvertimeHours } \| null }` |

A correction may be requested for a `missing` or `late` check-out with no
pending request. The time must be after check-in and the last break, not in
the future, earlier than a recorded late check-out, and at most 24 hours after
check-in. Requests are `attendance_corrections` documents (readable by the
employee, the Org Admin and Branch Managers of the branch; written only by the
server) and the entry gets `correctionStatus: pending`. Approval sets the
entry's `checkOutAt` to the requested time with `checkOutSource: correction`,
keeps the original late check-out as `recordedCheckOutAt` and any
`sessionClosure`, marks it `status: present`, `checkoutStatus: corrected`,
`reviewStatus: verified`, and recomputes the shift date's overtime against
the accepted windows. Rejection only sets `correctionStatus: rejected`.
Correction documents carry `scheduledHours`. The earlier post-hoc overtime
review (`ReviewOvertime`, and an overtime decision with a correction) was
removed; there is no pending or rejected overtime on attendance any more.

Timing settings live in `organization_settings/{organizationId}`:
`earlyCheckInMinutes` (0-480, default 120), `checkoutReminderMinutes` (0-240,
default 30), `overtimeReviewMinutes` (0-720, default 240) and
`maxSessionHours` (8-24, default 16). Missing or invalid values use the
defaults. Early-arrival, threshold and statutory overtime rules are not
modelled.

### Overtime requests

Overtime is agreed before it is worked (`016_overtime_requests.sql`, table
`overtime_request`; apply it before deploying the functions that use it). A
manager or Org Admin asks an employee to work a window, or an employee asks
for one, and the other side accepts or declines before the window starts. Only
worked time inside an accepted window counts as paid overtime; there is no
second review. Branch Managers' own overtime is not supported yet.

| Operation | Who may call | Key vars | Response |
| --- | --- | --- | --- |
| `CreateOvertimeRequest` | Employee (for themselves, a branch they are assigned to); Org Admin; Branch Manager (active branch) for an active employee of that branch | `branchId`, `employeeMemberId` (managers only), `startAt`, `endAt` (ISO), `reason` (1-500), `requestId?`; Branch Manager supplies `activeBranchId` | `{ overtimeRequest }` |
| `RespondToOvertimeRequest` | The side that did not ask: the employee for a manager's request; Org Admin or a Branch Manager of the branch (active branch) for an employee's | `id`, `decision` (`accept`\|`decline`), `note?` | `{ overtimeRequest }` |
| `CancelOvertimeRequest` | The employee, or a manager of the branch, on a pending or accepted request | `id` | `{ overtimeRequest }` |
| `ListOvertimeRequests` | Employee (own); Org Admin (organization, optional `branchId`); Branch Manager (`activeBranchId`) | `status?` (`pending`\|`accepted`\|`declined`\|`cancelled`\|`expired`), `limit`, `offset` | `{ overtimeRequests, total }` |

A request has `startAt`, `endAt`, `reason`, `status`, `initiatedBy`
(`employee`\|`manager`), `requestedBy*`, `respondedBy*`, `respondedAt`,
`responseNote`, plus the branch and employee. Rules: the window must start in
the future, last 15 minutes to 16 hours, and not overlap the employee's
scheduled shift (the day before is checked too, for night shifts) or another
pending or accepted request of theirs. A pending request can only be answered
before `startAt`; one whose window has started reads as `expired` (derived
when read, never stored). Accepted or pending requests can be cancelled until
the window starts, by either side. Creation is idempotent with `requestId`.

Attendance reads the employee's accepted windows when a session is closed
(check-out, an approved correction, finished flagged off-site work) and writes
`approvedOvertimeHours` and `overtimeRequestIds` as described above. Work
outside a window is never paid, so leaving late without a window only adds
extra (unpaid) time. Payroll still pays `approvedOvertimeHours`, limited to the
hours worked beyond the schedule that day. Organization deletion includes the
table; branch and member deletion blockers count overtime requests.

### Location tracking during a shift

An optional organization setting makes the employee's Android phone check its
position during a shift. The checking, the timers and the employee's warning
all happen on the phone with no server calls; the server is called only to
report. Settings in `organization_settings/{organizationId}`:
`trackLocationDuringShift` (boolean, default false; it is only effective while
`requireGeolocation` is not false), `locationWarningMinutes` (1-120, default
10) and `locationAlertMinutes` (2-240, default 15, always greater than the
warning). `getAttendanceSelfiePolicy` returns the three effective values with
the rest of the attendance policy, so the phone learns them at check-in with no
extra call. Both Employees and Branch Managers who record their own attendance
are tracked.

On the phone: from check-in to check-out a position is read about every 30
seconds and compared with the branch geofence. A reading with poor accuracy
(over 100 m) is ignored. Two outside readings in a row start an outside
period; two inside readings in a row end it. Location services or permission
switched off count as outside. Breaks and off-site assignments pause tracking.
After `locationWarningMinutes` outside the employee gets a local notification.
After `locationAlertMinutes` the phone reports. Outside periods shorter than
that are never reported.

| Operation | Who may call | Key vars | Response |
| --- | --- | --- | --- |
| `ReportLocationAlert` | Employee or Branch Manager with an open session | `outsideSince` (ISO), `reason` (`outside` \| `locationOff`), optional `latitude`+`longitude` (both or neither) and `accuracyMeters` | `{ alert: { id, status: "open" } }` |
| `ReportLocationReturn` | The same employee | `alertId`, `returnedAt` (ISO) | `{ alert: { id, status: "closed", durationSeconds } }` |
| `ReportTrackingHeartbeat` | Employee or Branch Manager | `status` (`inside` \| `outside` \| `unavailable` \| `paused`), `trackingSince` (ISO: when this continuous run of tracking began), `previousRunEndedAt?` (ISO: after a restart, when the previous run ended) | `{ tracking: "on" \| "off" \| "noSession", gap }` |
| `ReviewLocationAlert` | Org Admin (own org); Branch Manager (active branch, employees only, never their own or another manager's) | `id`, `decision` (`authorize`, which needs a `note`, \| `unauthorize`), `note?`; Branch Manager supplies `activeBranchId` | `{ alert: { id, authorization, unauthorizedOutsideSeconds, outsideAlertCount } }` |

`ReportLocationAlert` is refused unless tracking is on, the session is open,
the period started after check-in and not in the future, and it lasted about
the alert time (a minute of slack). The alert id is derived from the employee,
session and start time, so a retried report is the same alert. A new report
closes an earlier open period of the session whose return the phone never
reported (end estimated). `ReportLocationReturn` clamps the end between the
start and now and is idempotent.

`ReportLocationReturn` also takes an optional boolean `estimated`, set when the
phone could not see the real end (it was off or the app was closed): the end is
then the last time it was known to be outside, and the alert is marked
`endEstimated`. `reason` can also be `mockedLocation`: Android reported the
position as coming from a mock-location app, which counts as outside.

**Interrupted tracking (force-stop, shutdown, restart, killed app).** While
tracking, the phone sends a heartbeat about every 10 minutes (`trackingHeartbeatMinutes`
in the attendance policy), also while paused for a break or an off-site
assignment. Each says when the phone's current continuous run of tracking began;
after a restart it also says when the previous run ended. The server compares
that with the last heartbeat time (its own clock):

- A run that began before the last heartbeat covers it: the phone only had no
  signal, so there is no gap, however long the silence.
- Otherwise the break from where the previous run ended (else the last
  heartbeat) to where this run began is a gap. A gap of at least the alert
  time becomes a closed `kind: "gap"` alert with `reason: "trackingInterrupted"`.
  The first heartbeat of a session (for example after a manager recorded the
  check-in) only starts the watch, and a session last seen paused is exempt.
- If the phone never comes back, the 15-minute sweep opens an **open** gap
  alert for any tracked session silent for the alert time plus one heartbeat
  (25 minutes by default), starting at the last heartbeat. The next heartbeat
  closes it with the real gap, or voids it (`status: "voided"`, not shown) if the
  run turns out to have been continuous. A check-out closes a gap still open at
  that moment with an estimated end.
- Self check-in in an organization that tracks marks the session as expected to
  report from check-in, so a phone that never starts tracking (declined consent,
  app killed right away) is flagged too.

Whether a gap adds to the unauthorized total is a per-organization choice:
`countTrackingGapsAsUnauthorized` (default true). It is read when the gap
closes and stored on the alert as `counted`; when false the manager still sees
the gap but it adds nothing. Managers authorize gaps like any other period (a
flat battery, say). None of this needs the phone to be reachable: the server
detects a silent phone itself.

Alerts are `location_alerts/{id}` documents with `kind` (`outside` \| `gap`),
`status` (`open` \| `closed` \| `voided`),
`reason`, `outsideSince`, `endedAt`, `endEstimated`, `durationSeconds`, `counted`,
`authorization` (`pending` \| `authorized` \| `unauthorized`), the last known
position of the report and the review fields. Only the alert, never a trail of
positions, is stored. Rules: read by the employee, the Org Admin, and a Branch
Manager of the branch for employees' alerts only; written only by these
operations. A check-out, or closing a session over its limit, closes any alert
still open at that time with `endEstimated: true`.

The attendance entry carries the session's unauthorized time outside:
`unauthorizedOutsideSeconds` and `outsideAlertCount`, the closed alerts a
manager has not authorized (and, for gaps, only when the organization counts
gaps). Authorizing a period removes it from the total
(and "unauthorize" puts it back). This is tracking only: it does not change
attendance status or pay.

### Push notifications

The server sends push notifications (Firebase Cloud Messaging) to the Android
app for events that need a person. The in-app screens and lists stay the
record: a push only prompts. A phone registers after sign-in and the server
keeps its token in `device_tokens/{hash of the token}` (`uid`, `organizationId`,
`role`, `platform`, `appVersion`, timestamps). Clients cannot read or write
that collection; `firestore.rules` has no rule for it, so it is closed.

| Operation | Who may call | Key vars | Response |
| --- | --- | --- | --- |
| `RegisterDeviceToken` | Employee, Branch Manager, Org Admin | `token`, `platform` (`android`), `appVersion?` | `{ registered: true }` |
| `UnregisterDeviceToken` | The same roles | `token` | `{ removed }` (only the caller's own phone) |

A token belongs to one user: registering it again for another user (a shared
phone) moves it. A user keeps at most 10 phones; the least recently updated are
dropped. FCM tokens it reports as invalid are deleted when a send fails.
Platform roles are not notified.

Sending is best-effort and happens after the action has committed. A failure to
find recipients or to send is logged (never the message or the token) and never
changes the result of the action. Each message has a title and body and
`data: { type, route }` with the Android channel `workaxis_alerts`. The route is
chosen per recipient role, so a manager and an employee tapping the same kind
of notification land on their own screens. Notifications carry names, counts
and times only, never coordinates.

| Event | Goes to | Sent by |
| --- | --- | --- |
| Check-out reminder (`checkoutReminderMinutes` after the shift) | The employee | 15-minute sweep, once per session |
| Check-out overdue | The employee and the branch's managers and admins | Sweep |
| Session limit exceeded | The employee and the branch's managers and admins | Sweep |
| Check-out correction requested (also when an over-limit session is closed) | Branch managers and Org Admins | `RequestCheckoutCorrection`, `CloseSessionWithCorrection` |
| Correction approved or rejected | The employee | `ReviewCheckoutCorrection` |
| Overtime requested by a manager | The employee | `CreateOvertimeRequest` |
| Overtime requested by an employee | Branch managers and Org Admins | `CreateOvertimeRequest` |
| Overtime accepted or declined | Whoever asked | `RespondToOvertimeRequest` |
| Overtime cancelled | The other side (the employee, or the branch's managers and admins) | `CancelOvertimeRequest` |
| Outside the geofence, location off, fake location | Branch managers and Org Admins; a Branch Manager's own alert to Org Admins only | `ReportLocationAlert` |
| Tracking interrupted | Same as above | `ReportTrackingHeartbeat` and the sweep |
| Leave request submitted | Branch managers and Org Admins (a Branch Manager's own request: Org Admins only) | `SubmitLeaveRequest` |
| Leave decided | The applicant | `ReviewLeaveRequest` |
| Return submitted | Branch managers and Org Admins | `SubmitReturn`, `SubmitReturnBatch` |
| Return decided | The submitter | `UpdateReturnRecordReview`, `UpdateReturnRecordStatus` |
| Off-site work assigned | The assignee | `CreateOffSiteWorkAssignment` |
| Off-site work completed or unable to complete | The manager who assigned it | `RecordOffSiteWorkMilestone` |

The person who caused an event is never notified about it. A retried request
(same `requestId`) that finds the first attempt's result does not notify again.
The sweep keeps `checkoutReminderAt` and `reminderSent` on the session state
(sessions open before this existed get no reminder). The employee's on-phone
location warning stays a local notification: it must work with no server call.

### Leave policy and paid leave

Leave types are defined per organization (`013_leave_policies.sql`):
`leave_type` (name, `paid`, archived flag), `leave_type_allowance` (yearly
days and carry-forward, effective-dated) and `organization_leave_policy`
(monthly accrual on or off, effective-dated). A database trigger gives every
new organization only the built-in Unpaid leave type (never paid, cannot be
removed) and yearly availability; Org Admins add their own paid types.
Migration 013 replaces the former fixed `leave_request.leave_type` code with
`leave_type_id` and expects no existing leave requests (pre-production).

| Operation | Who may call | Key vars | Response keys |
| --- | --- | --- | --- |
| `ListLeaveTypes` | Any organization member | — | `leaveTypes` = `[{id, name, paid}]` (active) |
| `GetLeavePolicy` | Org Admin | — | `leavePolicy` = `{monthlyAccrual, leaveTypes: [{id, name, paid, yearlyDays, carryForward}]}` (allowances in force today) |
| `SaveLeaveType` | Org Admin | optional `id`, `name`, `yearlyDays` (0–366, two decimals), `carryForward` | `leaveType` |
| `ArchiveLeaveType` | Org Admin | `id` (not the unpaid type) | `leaveType` |
| `SetLeaveAccrual` | Org Admin | `monthlyAccrual` | `leavePolicy` |
| `PreviewLeaveRequest` | Applicant (`leaveTypeId`, `startDate`, `endDate`, optional `id` of the request being edited) or reviewer (`id`; Branch Manager also `activeBranchId`) | | `leavePreview` = `{leaveTypeId, availableDays, workdays, paidDays, unpaidDays}` |

Leave requests carry `leaveTypeId` (rows also return `leaveTypeName` and
`leaveTypePaid`); `SubmitLeaveRequest` and `UpdateMyPendingLeaveRequest`
require `leaveTypeId`, an active type of the caller's organization.

Whether an approved leave day is paid is decided by the leave ledger
(`functions/src/payroll/leaveLedger.ts`), walking the member's approved leave
in date order:

- Only scheduled working days count (excluding selected weekly days off), and only between
  the joining and relieving dates.
- A day is paid while at least one whole day of the type's allowance remains;
  later days are unpaid. Applying beyond the balance is allowed.
- The yearly allowance is pro-rated from the joining month in the joining year.
- With monthly accrual, 1/12 of the yearly allowance becomes available each
  month and unused accrual stays available for the rest of the year; without
  it the year's allowance is available from January.
- Unused days lapse on 31 December unless the type's allowance in force that
  day carries forward; carried days add to the next year.
- The allowance accrues 1/12 per month, each month at the rate in force when
  it began, so an allowance change takes effect from the next month; the
  accrual setting takes effect from the day it is changed (Asia/Kolkata).
  Earlier days, and payroll for them, do not change.
- The Unpaid leave type is never paid.
 Migration 010 was applied to production
on 22 November 2026. The legacy Firestore backfill callable has been removed.
