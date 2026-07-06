Github2Synology
===============
A Bash script designed to run on the Synology DS range of file storage servers (tested on DSM 7.4) to backup all repositories (and wikis) for a user from Github. Handles any number of repositories by following Github's pagination, not just the first 100.

Can be run either directly on DSM, or as a Docker container (recommended - see below) so you don't depend on DSM's bundled git/curl/jq at all.

Running with Docker (recommended)
==================================
This is the easiest way to run it on a Synology - via Container Manager (DSM 7.2+) or plain `docker compose` over SSH.

1. Copy `.env.example` to `.env` and fill in `OAUTH_TOKEN` (see the token scopes below).
2. `docker compose up -d --build`
3. Backups land in `./backup` on the host (configurable via `BACKUP_HOST_PATH` in `.env`), and the container re-runs the backup every `RUN_INTERVAL` seconds (default: daily).

By default the container clones over HTTPS using your token, so no SSH keys are needed. To use SSH instead, set `CLONE_PROTOCOL=ssh` in `.env` and uncomment the `~/.ssh` volume mount in `docker-compose.yml`.

Useful overrides (set as environment variables or in `.env`):
* `RUN_ONCE=true` - run a single backup pass and exit (e.g. `docker compose run --rm -e RUN_ONCE=true github2synology`)
* `RUN_ON_START=false` - don't back up immediately on container start; wait for the first interval instead
* `TZ` - timezone for log timestamps

Running directly on DSM
========================
* Ensure you have `git` installed on the Synology - either the official "Git Server" package from Package Center, or the SynoCommunity build. The script auto-detects common install locations; set `GIT_BIN` in the script if yours isn't found automatically. The script also needs cURL and [jq](https://stedolan.github.io/jq/), both of which are standard on DSM.

* Now login to Github and go to [https://github.com/settings/tokens](https://github.com/settings/tokens) and create a personal access token (classic or fine-grained) with the following scopes:
    - repo (repo itself including all subs) - Full control of private repositories
    - admin:org read:org - Read org and team membership

* Add this token as the `OAUTH_TOKEN` near the top of the `github2synology.sh` script (or export it as an environment variable of the same name). (`OAUTH_TOKEN="[PUT YOUR TOKEN HERE BETWEEN THE QUOTES]"`)
* Ensure the `BACKUP_PATH` is correct. (`BACKUP_PATH="/volume1/serverBackups/github/backup"`)
* By default the script clones over SSH (`CLONE_PROTOCOL="ssh"`), which requires SSH key/agent forwarding (see below). Set `CLONE_PROTOCOL="https"` instead to clone using the token itself for authentication, with no SSH keys required.
* Copy the script over to your Synology and run it (all via SSH, or via Task Scheduler)

Problems?
=========
Getting "Access forbidden/Repository not found" issues?
-------------------------------------------------------
This is because the Synology doesn't have access to your Github repositories. The "best (most secure)" way to resolve this is just to enable "SSH Key forwarding" from your Mac/PC to the Synology so it uses your SSH keys for authentication.

On Mac and Linux command line, you should be able to just create/edit `~/.ssh/config` and add:

```
Host [synology]
   ForwardAgent yes
```
   
(replacing synology with the IP/name of your Synology)

In PuTTy on Windows, this is under `Connection`->`SSH`->`Auth`->`Authentication parameters : Allow Agent Forwarding` (ensure Pagaent is running with a Github recognised key).

To test if this is setup correctly, try running from the Synology:
```ssh -T git@github.com```
you should get back:
```Hi xxxxx! You've successfully authenticated, but GitHub does not provide shell access.```

Alternatively, set `CLONE_PROTOCOL="https"` in the script to authenticate with your token instead, avoiding the need for SSH keys on the Synology entirely.

Does it back up more than 100 repositories?
--------------------------------------------
Yes. The script follows the Github API's `Link: ...; rel="next"` HTTP header and keeps fetching pages until there are no more, so all of your repositories are backed up regardless of count.

git binary not found?
----------------------
The script checks a handful of common locations (`/usr/bin/git`, the official Git Server package path, and the older SynoCommunity path) and falls back to whatever `git` is on your `PATH`. If none of those match your install, set `GIT_BIN="/path/to/git"` near the top of the script.