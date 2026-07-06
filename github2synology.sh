#!/bin/bash
# A script to backup Github repositories to a Synology.
# By Richard Bairwell. http://www.bairwell.com
# MIT Licenced. https://github.com/bairwell/github2synology
#
# Modernised for DSM 7.4:
#  - Follows the Github API "Link" (rel="next") header so backups are no
#    longer capped at the first 100 repositories.
#  - Auto-detects the git binary instead of a hard-coded/broken path.
#  - Uses "Authorization: Bearer" (works for both classic and fine-grained
#    Personal Access Tokens) instead of the legacy "token" scheme.
#  - Uses the ssh_url/clone_url fields returned by the API instead of
#    fragile string substitution.
#  - Fixes broken "true"===${VAR} comparisons (these were always truthy,
#    regardless of the value, so private/wiki detection never worked).
#  - Fails fast with a clear message on auth/rate-limit errors instead of
#    silently doing nothing.
#  - Continues past a single repo/wiki failure instead of aborting the run.

# All settings below can be hard-coded here OR supplied as environment
# variables of the same name (handy when running under Docker) - an
# environment variable always takes precedence over the default shown.

# token from https://github.com/settings/tokens (classic) or
# https://github.com/settings/personal-access-tokens/new (fine-grained)
OAUTH_TOKEN="${OAUTH_TOKEN:-[PUT YOUR TOKEN HERE BETWEEN THE QUOTES]}"
# where should the files be saved
BACKUP_PATH="${BACKUP_PATH:-/volume1/serverBackups/github/backup}"
# how to clone: "ssh" (default, needs SSH agent forwarding/keys) or "https"
# (uses the token itself for authentication, no SSH keys required)
CLONE_PROTOCOL="${CLONE_PROTOCOL:-ssh}"
# override if auto-detection below doesn't find your git binary
GIT_BIN="${GIT_BIN:-}"

# you shouldn't need to change anything below here.

log() {
    printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1"
}

die() {
    log "ERROR: $1"
    exit 1
}

find_git() {
    if [ -n "${GIT_BIN}" ]; then
        return
    fi
    CANDIDATES="
        /usr/bin/git
        /usr/local/bin/git
        /usr/local/git/bin/git
        /var/packages/Git/target/usr/bin/git
        /var/packages/Git/target/usr/local/git/bin/git
        /volume1/@appstore/Git/usr/bin/git
        /volume1/@appstore/Git/usr/local/git/bin/git
        /volume1/@appstore/git/bin/git
    "
    for CANDIDATE in ${CANDIDATES}; do
        if [ -x "${CANDIDATE}" ]; then
            GIT_BIN="${CANDIDATE}"
            return
        fi
    done
    if command -v git >/dev/null 2>&1; then
        GIT_BIN="$(command -v git)"
        return
    fi
    die "Could not find a git binary. Install the Git Server package or set GIT_BIN manually."
}

command -v curl >/dev/null 2>&1 || die "curl is required but was not found."
command -v jq >/dev/null 2>&1 || die "jq is required but was not found."
[ -n "${OAUTH_TOKEN}" ] && [ "${OAUTH_TOKEN}" != "[PUT YOUR TOKEN HERE BETWEEN THE QUOTES]" ] || die "Please set your OAUTH_TOKEN first."

find_git
log "Using git binary: ${GIT_BIN}"

TOTALCOUNTER=0
API_URL="https://api.github.com/user/repos?type=all&per_page=100&page=1"
HEADERS_FILE="$(mktemp)"
BODY_FILE="$(mktemp)"
trap 'rm -f "${HEADERS_FILE}" "${BODY_FILE}"' EXIT

fetch_fromUrl() {
    log "Fetching from ${API_URL}"
    HTTP_STATUS=$(curl -s -D "${HEADERS_FILE}" -o "${BODY_FILE}" -w '%{http_code}' \
        -H "Authorization: Bearer ${OAUTH_TOKEN}" \
        -H "Accept: application/vnd.github+json" \
        -H "X-GitHub-Api-Version: 2022-11-28" \
        "${API_URL}")

    if [ "${HTTP_STATUS}" != "200" ]; then
        ERROR_MESSAGE=$(jq -r '.message // "unknown error"' "${BODY_FILE}" 2>/dev/null)
        die "Github API request failed (HTTP ${HTTP_STATUS}): ${ERROR_MESSAGE}"
    fi

    REPOS=$(jq -r '.[] | "\(.full_name)\t\(.private)\t\(.ssh_url)\t\(.clone_url)\t\(.has_wiki)"' "${BODY_FILE}")

    if [ -n "${REPOS}" ]; then
        while IFS=$'\t' read -r REPONAME PRIVATEFLAG SSHURL CLONEURL HASWIKI; do
            [ -n "${REPONAME}" ] || continue
            TOTALCOUNTER=$((TOTALCOUNTER + 1))
            backup_repo "${REPONAME}" "${PRIVATEFLAG}" "${SSHURL}" "${CLONEURL}" "${HASWIKI}"
        done <<< "${REPOS}"
    fi

    # follow pagination via the Link header (rel="next") so we are not
    # capped at a single page of 100 repositories.
    API_URL=$(grep -i '^Link:' "${HEADERS_FILE}" | grep -o '<[^>]*>; rel="next"' | sed -e 's/^<//' -e 's/>.*$//')
}

repo_url_for() {
    # $1 = ssh_url, $2 = clone_url (https)
    if [ "${CLONE_PROTOCOL}" = "https" ]; then
        # embed the token so DSM doesn't need SSH agent forwarding/keys
        echo "$2" | sed -e "s#https://#https://${OAUTH_TOKEN}@#"
    else
        echo "$1"
    fi
}

backup_repo() {
    REPONAME="$1"
    PRIVATEFLAG="$2"
    SSHURL="$3"
    CLONEURL="$4"
    HASWIKI="$5"

    GITURL=$(repo_url_for "${SSHURL}" "${CLONEURL}")
    mkdir -p "${BACKUP_PATH}/${REPONAME}"
    REPOPATH="${BACKUP_PATH}/${REPONAME}/code"

    if [ -d "${REPOPATH}" ]; then
        log "PULLING Repo: ${REPONAME} from ${GITURL} to ${REPOPATH}"
        (cd "${REPOPATH}" && "${GIT_BIN}" pull) || log "WARNING: pull failed for ${REPONAME}"
    else
        log "CLONING Repo: ${REPONAME} from ${GITURL} to ${REPOPATH}"
        if "${GIT_BIN}" clone "${GITURL}" "${REPOPATH}"; then
            if [ "${PRIVATEFLAG}" = "true" ]; then
                touch "${BACKUP_PATH}/${REPONAME}/private"
            fi
        else
            log "WARNING: clone failed for ${REPONAME}"
            return
        fi
    fi

    if [ "${HASWIKI}" = "true" ]; then
        WIKIPATH="${BACKUP_PATH}/${REPONAME}/wiki"
        WIKIURL=$(echo "${GITURL}" | sed -e 's/\.git$/.wiki.git/')
        if [ -d "${WIKIPATH}" ]; then
            log "PULLING Wiki: ${REPONAME} from ${WIKIURL} to ${WIKIPATH}"
            (cd "${WIKIPATH}" && "${GIT_BIN}" pull) || log "WARNING: wiki pull failed for ${REPONAME}"
        else
            log "CLONING Wiki: ${REPONAME} from ${WIKIURL} to ${WIKIPATH}"
            # has_wiki=true doesn't guarantee a wiki page was ever created,
            # so a missing-repository failure here is expected/benign.
            "${GIT_BIN}" clone "${WIKIURL}" "${WIKIPATH}" 2>/dev/null || log "INFO: no wiki content for ${REPONAME}"
        fi
    fi
}

while [ -n "${API_URL}" ]; do
    fetch_fromUrl
done

log "${TOTALCOUNTER} repositories updated"
