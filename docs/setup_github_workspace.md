# learningPath — Setup Guide

How this project's development environment was set up: a Snowflake workspace
connected to this GitHub repository, so code can be written in Snowflake and
committed and pushed to GitHub.

> Status: covers environment and repository setup only. Pipeline setup (stages,
> tables, dbt, agent, app) will be added as those components are built; see
> [technical_manual.md](technical_manual.md).

## 1. Prerequisites

| Item | Value used in this project |
| --- | --- |
| Snowflake user and role | A user with a role that has `CREATE INTEGRATION` on the account (here: `ALL_USERS_ROLE`) |
| Warehouse | `COMPUTE_WH` |
| Database / schema | `BOOTCAMP.LEARNINGPATH` (project schema, see `sql/setup_schema.sql`) |
| GitHub account | `MahnazAkbariKasten` |
| Repository | `https://github.com/MahnazAkbariKasten/learningPath` |

All steps are done in a web browser (Snowsight and github.com). No local tools are
required.

## 2. Create the GitHub repository

1. On github.com, create a new repository named `learningPath` under your account.
2. Make sure it has **at least one commit**, e.g. by selecting "Add a README" when
   creating it or adding a file afterwards.
   *Why:* Snowflake Git workspaces don't support empty repositories; they need at
   least one branch.

## 3. Create a Snowflake API integration for GitHub

An API integration is a Snowflake object that tells Snowflake which external Git
URLs it may connect to and how to authenticate. Run in Snowsight (SQL):

```sql
CREATE API INTEGRATION IF NOT EXISTS MANA_GITHUB_INTEGRATION
  API_PROVIDER = git_https_api
  API_ALLOWED_PREFIXES = ('https://github.com/MahnazAkbariKasten')
  API_USER_AUTHENTICATION = (TYPE = SNOWFLAKE_GITHUB_APP)
  ENABLED = TRUE
  COMMENT = 'Git access for learningPath (MahnazAkbariKasten)';
```

- `API_ALLOWED_PREFIXES` limits the integration to repositories under this GitHub
  account.
- `SNOWFLAKE_GITHUB_APP` means each user signs in with their own GitHub account
  through the Snowflake GitHub App (OAuth). No token is stored in Snowflake.

Verify:

```sql
DESCRIBE API INTEGRATION MANA_GITHUB_INTEGRATION;
```

Expected: `ENABLED = true`, `API_PROVIDER = GIT_HTTPS_API`,
`API_ALLOWED_PREFIXES = https://github.com/MahnazAkbariKasten`,
`API_USER_AUTHENTICATION = {TYPE=SNOWFLAKE_GITHUB_APP}`.

## 4. Install the Snowflake GitHub App on the repository

**This step is required for pushing.** Signing in through OAuth only *authorizes*
the app (it can confirm who you are). It must also be *installed* on the repository
before it can write to it.

1. On GitHub: profile picture » **Settings** » **Applications**.
2. Under **Authorized GitHub Apps**, click **snowflakedb** to open the app page.
   (It appears there after the first OAuth sign-in from Snowsight; if it isn't
   there yet, do step 5 first and come back.)
3. Click **Install** (or **Configure**) and choose your account.
4. **Repository access:** *Only select repositories* → `learningPath`.
5. Confirm. The app needs **Contents: Read and write**.

Verify: **Settings » Applications » Installed GitHub Apps** lists **snowflakedb**
with access to `learningPath`.

## 5. Create the Git-connected workspace

Existing Snowflake workspaces can't be connected to Git, so a new one is created
from the repository. This is done only in the Snowsight UI.

1. Snowsight » **Projects** » **Workspaces**.
2. Workspace menu » **From Git repository**.
3. Fill in:
   - **Repository URL:** `https://github.com/MahnazAkbariKasten/learningPath.git`
   - **Workspace name:** `learningPath`
   - **API integration:** `MANA_GITHUB_INTEGRATION`
   - **Authentication:** OAuth2
4. Sign in to GitHub when prompted and approve.
5. Create the workspace.

The role selected in your Snowsight user menu decides which integrations you can
pick in this dialog. The workspace itself belongs to your user, not to the role.

## 6. Add `.gitignore`

At the repository root, create `.gitignore` so private and generated files are never
committed:

```
# Private notes and reviews (not for the public repo)
developer_resources/project_notes.md
developer_resources/proposal_feedback.md

# Secrets and local environment
.env
*.pem
*.p8

# Python and dbt artifacts
__pycache__/
.venv/
target/
dbt_packages/
logs/

# Snowsight workspace cache
.snowflake/
**/.folder
.temp/
```

- `.gitignore` itself **is** committed (it shows as **A**, added), so the rules apply
  to every copy of the repository.
- Rules are path patterns. If a file is moved, update its rule, or the file will be
  picked up again.
- **Add `.snowflake/` before the first commit.** Snowsight keeps a workspace cache
  there that stores copies of workspace files, including ignored ones such as the
  private notes. Ignoring the notes alone does not keep their text out of the repo.
- `**/.folder` hides the empty placeholder file that can appear when a new folder is
  created; `.temp/` holds files attached in the Cortex Code chat (for example a PDF).
- A rule only stops *new* files from being committed. A file that was committed
  before the rule existed stays in the repository until it is deleted there (for
  example on github.com: open the file → **…** → **Delete file**).

## 7. Add project files, commit, and push

1. Add the project files to the workspace (`docs/`, `python/`).
2. Open the workspace's Git panel and review the changes:
   - Files to publish are marked **A** (added), **M** (modified), or **D**
     (deleted).
   - Files covered by `.gitignore` must **not** appear. If they do, fix the rule
     before committing.
3. Write a commit message and select **Commit & push**.

## 8. Verify

On `https://github.com/MahnazAkbariKasten/learningPath`, check:

- **Present:** `.gitignore`, `docs/`, `python/`
- **Absent:** everything listed in `.gitignore`

If a private file was pushed by mistake, deleting it in a new commit is not enough:
it stays in the Git history. Remove it from the history and rotate anything
sensitive it contained.

## 9. Troubleshooting

| Symptom | Cause | Fix |
| --- | --- | --- |
| Workspace creation fails on an empty repo | The repository has no branch | Add a README or any file on GitHub, then retry |
| Push fails with an access error | The snowflakedb app is authorized but **not installed** on the repo | Step 4 |
| No GitHub sign-in option in the workspace | Workspace was created without OAuth | Create the workspace again (step 5) choosing OAuth2 |
| An ignored file still shows as **A** | The `.gitignore` path doesn't match the file's actual path (e.g. the file was moved) | Correct the rule; check for typos, leading `#`, or extra spaces |
| Integration missing from the workspace dialog | The current role lacks `USAGE` on it | Switch role in the Snowsight user menu |

### Alternative: personal access token
If OAuth can't be used, a fine-grained GitHub token can be used instead:

1. GitHub » Settings » Developer settings » Fine-grained tokens: access to
   `learningPath` only, **Contents: Read and write**, with an expiry date.
2. Store it in a Snowflake secret yourself, in a Snowsight SQL file. Never paste a
   token into chat or commit it.
3. Create an API integration that allows that secret, and select *Personal access
   token* when creating the workspace.

A secret owned by a shared role can be used by everyone with that role, so keep the
token's scope narrow and its expiry short.

## 10. Security notes

- No credentials are stored in this repository.
- The API integration only allows URLs under `https://github.com/MahnazAkbariKasten`.
- The integration is owned by a shared role, so others with that role could change
  it; they can't push to this repository, because pushing requires their own GitHub
  login and the app is installed only on this repo.
