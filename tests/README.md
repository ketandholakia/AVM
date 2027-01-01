# Native integration checks

These harnesses exercise Firebird transactions and VCL screens. They require
Windows, Delphi 13, Firebird 5 and a compatible 32-bit Firebird client.

**Run only against a newly created disposable database.** The tests create and
modify test users, customers, orders, artwork, permissions, triggers and CTP sets.
Never point a test executable at a production database or production artwork
storage.

## Prepare

1. Create a fresh UTF8 Firebird database at a unique test-only server path.
2. Apply every migration in `sql/`, in numeric order.
3. In this disposable database only, set the seeded admin user's
   `MUST_CHANGE_PASSWORD` to `FALSE` to enable the service-level tests.
4. Build each harness from the repository root, with output in a local folder:

```bat
mkdir build\tests
dcc32 -B -U"common;datamodules;forms;third_party\VittixDBGrid\source" -Ebuild\tests -NUbuild\tests tests\CTPSmoke.dpr
dcc32 -B -U"common;datamodules;forms;third_party\VittixDBGrid\source" -Ebuild\tests -NUbuild\tests tests\CTPUISmoke.dpr
```

Run those commands from a Delphi command prompt. Put an executable-specific INI
beside each test binary (for example `CTPSmoke.ini`). Use the structure of
`AWM.ini.sample`, but point it at the disposable database and a separate,
test-only absolute `ArtworkRoot`. Supply its database password through
`AWM_APP_PASSWORD` or the ignored local INI.

## Order workflow test

`OrderWorkflowSmoke` covers sign-in, the forced password change, order and job
entry, proof approval, production gates, hold, dispatch, close and duplication.

It needs its **own fresh** database with all migrations applied. Skip preparation
step 3: the test expects the seeded `admin` password and changes it itself. Point
its INI at the `AWM_APP` account, so that missing database grants show up too.

```bat
dcc32 -B -U"common;datamodules;forms;third_party\VittixDBGrid\source" -Ebuild\tests -NUbuild\tests tests\OrderWorkflowSmoke.dpr
```

It prints one line per check, writes `workflow-test-output\result.txt` beside the
executable and exits with code 1 on failure.

## Paste jobs test

`PasteJobsSmoke` covers reading cells copied from a spreadsheet and adding the
pasted jobs in one transaction. Prepare it like the order workflow test below,
with its own fresh database:

```bat
dcc32 -B -U"common;datamodules;forms;third_party\VittixDBGrid\source" -Ebuild\tests -NUbuild\tests tests\PasteJobsSmoke.dpr
```

## Database setup test

`DbWizardSmoke` covers the setup services and walks through the wizard. It needs
no prepared database: it creates its own beside the executable, uses the login
`AWM_SETUPTEST`, and removes both. Set `AWM_TEST_ADMIN_PASSWORD` to the local
server's `SYSDBA` password, and pass the scripts folder:

```bat
dcc32 -B -U"common;datamodules;forms" -Ebuild\tests -NUbuild\tests tests\DbWizardSmoke.dpr
build\tests\DbWizardSmoke.exe sql
```

Do not put "setup" in a test executable's name: Windows then asks to elevate it.

## CTP tests

Run `CTPSmoke.exe` first on a fresh fixture, then `CTPUISmoke.exe` against that
same fixture. The UI harness uses a timer to exercise modal dialogs, and needs
an interactive Windows desktop.

The service harness checks annual/user numbering, cross-order gangs, multiple
gangs per job, Ups, Pantones, PDF naming/content, export integrity, stale writes,
permission denials, audit rollback, frozen versions, review warnings, output and
the Order screens. The UI harness exercises creation, the per-artwork Ups dialog,
empty number reservation and the assigned artwork-version viewer.

After the initial service test creates its fixture user, simultaneous invocations
of `CTPSmoke.exe 30` can exercise concurrent reservations. Verify the count and
uniqueness of resulting CTP numbers in the disposable database.

## Existing approval tests

Build `tests\ExistingApprovalSmoke.dpr` with the same search/output options and
run it against a **separate fresh** migrated database and storage directory.
It checks original approval dates, evidence integrity, ACL denial, stale versions,
atomic rollback, history, production requirements and the ordinary proof workflow.

The tests write their own screenshots and result files beside the executable.
Drop disposable databases through Firebird after closing all test connections.
