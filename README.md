# AWM — Order / Artwork / Prepress Management

Windows desktop application built with Delphi VCL and Firebird. The application
is named AWM; its source repository is `ketandholakia/AVM`.

## Features

- Customers, orders, jobs, purchase-order attachments and order history.
- Artwork versions, managed files, customer proof decisions and existing approvals.
- Production preflight, final output, dispatch, job tickets and operational reports.
- Print preview, printing and PDF for the job list, order job sheet, job ticket and dispatch note. Layouts are the `.vrt` files in `reports\` (keep that folder beside `AWM.exe`); edit them with the [VittixReport](third_party/VittixReport/SOURCE.txt) designer. A layout text box should hold either plain text or a single `[Param.Name]`, not both: mixed text is evaluated as a formula.
- Users, roles, per-user allow/deny permissions and audit history.
- CTP gang jobs with annual numbering, approved-version assignments, per-artwork
  Ups, CMYK/Pantone plate counts, gang PDFs, finalization and output tracking.
- Vittix grids with runtime column configuration.

## Requirements

- Windows and Delphi 13 Florence (built with 13.1) with VCL and FireDAC; the current target is Win32.
- Firebird 5 server and command-line tools (`isql`, `gbak`).
- A compatible **32-bit** Firebird client library available to the application.
- For the PDF preview on the Documents screen: the Microsoft Edge WebView2
  Runtime, and the **32-bit** `WebView2Loader.dll` beside `AWM.exe` on every PC.
  The loader is in `build/native/x86/` of Microsoft's `Microsoft.Web.WebView2`
  NuGet package, or install **EdgeView2 SDK** from Delphi's GetIt manager.

VittixDBGridController runtime sources are included under `third_party/`.
Installing its IDE package is optional for building this project. Its MIT license
and upstream attribution are retained with the sources.

## Build

Open `AWM.dproj` in Delphi and build the Win32 target, or run:

```bat
build.cmd
```

The batch file expects Delphi at the standard Studio `37.0` installation path;
adjust it if Delphi is installed elsewhere. The `AWM.cfg` file supplies the unit
search paths. Obtain `fbclient.dll` from the matching Firebird distribution;
compiled binaries and client libraries are not committed.

## Configure and initialize

### Setup wizard

Start `AWM.exe` without an `AWM.ini` beside it and the database setup wizard
opens. Later, use **Database setup...** on the sign-in window or start with
`--mode=setup`.

- **Connect this PC to an existing AWM database:** for another workstation.
  Needs only the database login and its password.
- **Create or upgrade the database on the server:** needs a Firebird
  administrator password and `isql` on the PC. It creates the database if the
  file does not exist, applies the `sql` scripts, creates the database login
  and grants it `AWM_RUNTIME`. Take a verified backup before an upgrade.

The database login is the Firebird account AWM connects with. It is not a name
anyone types in the sign-in window: AWM users are created inside AWM.

The wizard writes `AWM.ini` only after the database login has connected, and
never saves the administrator password. The database login password is stored in
plain text unless you clear that option and set `AWM_APP_PASSWORD` instead.

### Manual setup

1. Copy `AWM.ini.sample` to `AWM.ini` beside the executable.
2. Set the Firebird host, database path, service-account username and artwork
   storage folder for your installation.
3. Create an empty Firebird database with the **UTF8** default character set.
4. Apply migrations `sql/001_initial_schema.sql` through
   `sql/010_runtime_role.sql` in order, as `SYSDBA` or a database owner whose login
   is not `AWM_APP` or `AWM_ADMIN` (those names are blocked until migration 010
   has run). The application requires schema version **10**.

For example, in an authenticated `isql` session, create a new database at your
chosen server-side path and run each script with `INPUT`. Never apply the initial
schema to an existing populated database. For upgrades, close the app, take a
verified backup, and apply only the migrations newer than the installed version.

The application also supports migration mode:

```bat
AWM.exe --mode=migrate
```

Set `AWM_MIGRATE_PASSWORD` in the local environment and configure a DDL-capable
database username for that operation. SQL scripts default to the `sql` folder
beside the executable; `--scripts=<folder>` overrides the location.

For normal operation, supply the Firebird account password through
`AWM_APP_PASSWORD`. An INI password is supported for local development, but the
real `AWM.ini` is ignored by Git. Database service credentials and application
user credentials are separate.

### Database service account

Run the application as a limited login, not `SYSDBA`. Once the migrations are
applied, have `SYSDBA` create the login if it does not exist:

```sql
CREATE USER AWM_APP PASSWORD '<secret>';
```

Migration 010 gives `AWM_APP` the `AWM_RUNTIME` role by default. For a different
login name, run `GRANT DEFAULT AWM_RUNTIME TO USER <login>;`. If you had granted
the old `AWM_APP` or `AWM_ADMIN` role to other logins, grant those logins again.

**Backup limitation:** the in-app verified backup runs `gbak` with the account
the application is signed in with. A limited login cannot do that, so take
backups with `SYSDBA` or the database owner.

The initial schema seeds application user `admin` with password `admin123` and
requires a password change at first sign-in. This bootstrap account is separate
from any accounts or passwords in an existing installation.

The sample disables development login prefill. Enable it only in a local INI if
needed; authentication and permissions still apply. `AutoLockMinutes` controls
idle session locking; zero disables the idle lock.

## CTP workflow

From the Order artwork table, select jobs with Ctrl+click and choose **CTP / Gang…**.
Create a numbered set or add the selection to an existing draft, then enter Ups
for each artwork. A gang can combine jobs from multiple orders, and each job can
appear in multiple gangs.

Numbers use the signed-in username, calendar year and annual sequence, for
example `KETAN-2027-0001`. The sequence restarts each 1 January per username.
Creating a set from **Work → CTP / Gang jobs** can reserve an empty draft first.

Prepare the layout manually and attach its matching PDF, such as
`KETAN-2027-0001.pdf`. Finalizing freezes the exact artwork versions, Ups, layout
details and PDF. Artwork or approval changes raise review warnings and block
finalization/output until resolved. Draft layout changes require an updated PDF.
CTP output tracking does not bypass job production requirements.

See [the CTP guide](docs/CTP-workflow.txt) for the detailed workflow.

## Source layout

| Folder | Contents |
| --- | --- |
| `common/` | Business rules, storage, reporting and shared UI helpers |
| `datamodules/` | Firebird connections and application sessions |
| `forms/` | VCL screens, mostly constructed in code |
| `sql/` | Ordered schema migrations |
| `third_party/` | Vendored Vittix grid sources and license |
| `tests/` | Native integration harnesses for disposable databases |

Local databases, backups, uploaded artwork, credentials, diagnostic output and
compiled binaries are excluded from the repository.
