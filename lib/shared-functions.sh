# shellcheck shell=bash
# shellcheck disable=SC2034
# shellcheck source-path=..

function read_config() {
  source "$TOOLKIT_ROOT/lib/default.rc"
  # shellcheck source=/dev/null
  source "$TOOLKIT_ROOT/config/overleaf.rc"

  if [[ $SERVER_PRO != "true" || $IMAGE_VERSION_MAJOR -lt 4 ]]; then
    # Force git bridge to be disabled if not ServerPro >= 4
    GIT_BRIDGE_ENABLED=false
  fi
}

function read_image_version() {
  IMAGE_VERSION="$(head -n 1 "$TOOLKIT_ROOT/config/version")"
  if [[ ! "$IMAGE_VERSION" =~ ^([0-9]+)\.([0-9]+)\.([0-9])+(-RC[0-9]*)?(-with-texlive-full)?$ ]]; then
    echo "ERROR: invalid version '${IMAGE_VERSION}'"
    exit 1
  fi
  IMAGE_VERSION_MAJOR=${BASH_REMATCH[1]}
  IMAGE_VERSION_MINOR=${BASH_REMATCH[2]}
  IMAGE_VERSION_PATCH=${BASH_REMATCH[3]}
}

function read_mongo_version() {
  local mongo_image=$(read_configuration "MONGO_IMAGE")
  local mongo_version=$(read_configuration "MONGO_VERSION")
  if [ -z "${mongo_version}" ]; then
    if [[ "$mongo_image" =~ ^mongo:([0-9]+)\.(.*)$ ]]; then
      # when running a chain of commands (example: bin/up -> bin/docker-compose) we're passing
      # SKIP_WARNINGS=true to prevent the warning message to be printed several times
      if [[ ${SKIP_WARNINGS:-null} != "true" ]]; then
        echo "-------------------  WARNING  ----------------------"
        echo "  Deprecation warning: the mongo image is now split between MONGO_IMAGE"
        echo "  and MONGO_VERSION configurations. Please update your config/overleaf.rc as"
        echo "  your current configuration may stop working in future versions of the toolkit."
        echo "  Example: MONGO_IMAGE=mongo"
        echo "           MONGO_VERSION=6.0"
        echo "-------------------  WARNING  ----------------------"
      fi
      MONGO_VERSION_MAJOR=${BASH_REMATCH[1]}
      MONGO_DOCKER_IMAGE="$mongo_image"
    else
      echo "---------------------  ERROR  -----------------------"
      echo "  The mongo image is now split between MONGO_IMAGE and MONGO_VERSION configurations."
      echo "  Please update your config/overleaf.rc."
      echo ""
      echo "  MONGO_VERSION must start with the actual major version of mongo, followed by a dot."
      echo "  Example: MONGO_IMAGE=my.dockerhub.com/custom-mongo"
      echo "           MONGO_VERSION=6.0-custom"
      echo "---------------------  ERROR  -----------------------"
      exit 1
    fi
  else
    if [[ ! "$mongo_version" =~ ^([0-9]+)\.(.+)$ ]]; then
      echo "---------------------  ERROR  -----------------------"
      echo "  Invalid MONGO_VERSION: $mongo_version"
      echo ""
      echo "  MONGO_VERSION must start with the actual major version of mongo, followed by a dot."
      echo "  Example: MONGO_IMAGE=my.dockerhub.com/custom-mongo"
      echo "           MONGO_VERSION=6.0-custom"
      echo "---------------------  ERROR  -----------------------"
      exit 1
    fi
    MONGO_VERSION_MAJOR=${BASH_REMATCH[1]}
    MONGO_DOCKER_IMAGE="$mongo_image:$mongo_version"
  fi

  if [[ "$MONGO_VERSION_MAJOR" -lt 6 ]]; then
    MONGOSH="mongo"
  else
    MONGOSH="mongosh"
  fi
}

function set_server_pro_image_name() {
  local version=$1
  local image_name
  if [[ -n ${OVERLEAF_IMAGE_NAME:-} ]]; then
    if [[ "$OVERLEAF_IMAGE_NAME" == *:* ]]; then
      image_name="${OVERLEAF_IMAGE_NAME%%:*}"
      version="${OVERLEAF_IMAGE_NAME##*:}"
    else
      image_name="$OVERLEAF_IMAGE_NAME"
    fi
  elif [[ $SERVER_PRO == "true" ]]; then
    image_name="quay.io/sharelatex/sharelatex-pro"
  else
    image_name="sharelatex/sharelatex"
  fi
  export IMAGE="$image_name:$version"
}

function set_git_bridge_image_name() {
  local version=$1
  local image_name
  if [[ -n ${GIT_BRIDGE_IMAGE:-} ]]; then
    image_name="$GIT_BRIDGE_IMAGE"
  else
    image_name="quay.io/sharelatex/git-bridge"
  fi

  # since we're reusing the GIT_BRIDGE_IMAGE environment variable, we check here if the version
  # has already been added to it, for scenarios where this function is called more than once
  if [[ "$image_name" == *"$version" ]]; then
    export GIT_BRIDGE_IMAGE="$image_name"
  else
    export GIT_BRIDGE_IMAGE="$image_name:$version"
  fi

}

function check_retracted_version() {
  if [[ "${OVERLEAF_SKIP_RETRACTION_CHECK:-null}" == "$IMAGE_VERSION" ]]; then
    return
  fi

  local version="$IMAGE_VERSION_MAJOR.$IMAGE_VERSION_MINOR.$IMAGE_VERSION_PATCH"
  if [[ "$version" == "5.0.1" ]]; then
    echo "-------------------------------------------------------"
    echo "---------------------  WARNING  -----------------------"
    echo "-------------------------------------------------------"
    echo "  You are currently using a retracted version, $version."
    echo ""
    echo "  We have identified a critical bug in a database migration that causes data loss in the history system."
    echo "  A new release is available with a fix and an automated recovery process."
    echo "  Please follow the steps of the recovery process in the following wiki page:"
    echo "  https://github.com/overleaf/overleaf/wiki/Doc-version-recovery"
    echo "-------------------------------------------------------"
    echo "---------------------  WARNING  -----------------------"
    echo "-------------------------------------------------------"
    exit 1
  fi
}

prompt() {
    read -p "$1 (y/n): " choice
    if [[ ! "$choice" =~ [Yy] ]]; then
        echo "Exiting."
        exit 1
    fi
}

rebrand_sharelatex_env_variables() {
  local filename=$1
  local silent=${2:-no}
  sharelatex_occurrences=$(set +o pipefail && grep -o "SHARELATEX_" "$TOOLKIT_ROOT/config/$filename" | wc -l | sed 's/ //g')
  if [ "$sharelatex_occurrences" -gt 0 ]; then
    echo "Rebranding from ShareLaTeX to Overleaf"
    echo "  Found $sharelatex_occurrences lines with SHARELATEX_ in config/$filename"
    local timestamp=$(date "+%Y.%m.%d-%H.%M.%S")
    local backup_filename="__old-$filename.$timestamp"
    echo "  Will create backup of config/$filename at config/$backup_filename"
    prompt "  Proceed with the renaming in config/$filename?"
    echo "  Creating backup file config/$backup_filename"
    cp "$TOOLKIT_ROOT/config/$filename" "$TOOLKIT_ROOT/config/$backup_filename"
    echo "  Replacing 'SHARELATEX_' with 'OVERLEAF_' in config/$filename"
    sed -i "s/SHARELATEX_/OVERLEAF_/g" "$TOOLKIT_ROOT/config/$filename"
    echo "  Updated $sharelatex_occurrences lines in config/$filename"
  else
    if [[ "$silent" != "silent_if_no_match" ]]; then
      echo "Rebranding from ShareLaTeX to Overleaf"
      echo "  No 'SHARELATEX_' occurrences found in config/$filename"
    fi
  fi
}

function check_sharelatex_env_vars() {
  local rc_occurrences=$(set +o pipefail && grep -o SHARELATEX_ "$TOOLKIT_ROOT/config/overleaf.rc" | wc -l | sed 's/ //g')

  if [ "$rc_occurrences" -gt 0 ]; then
    echo "Rebranding from ShareLaTeX to Overleaf"
    echo "  The Toolkit has adopted to Overleaf brand for its variables."
    echo "  Your config/overleaf.rc still has $rc_occurrences variables using the previous ShareLaTeX brand."
    echo "  Moving forward the 'SHARELATEX_' prefixed variables must be renamed to 'OVERLEAF_'."
    echo "  You can migrate your config/overleaf.rc to use the Overleaf brand by running:"
    echo ""
    echo "    toolkit$ bin/rename-rc-vars"
    echo ""
    exit 1
  fi

  local expected_prefix="OVERLEAF_"
  local invalid_prefix="SHARELATEX_"
  if [[ "$IMAGE_VERSION_MAJOR" -lt 5 ]]; then
    expected_prefix="SHARELATEX_"
    invalid_prefix="OVERLEAF_"
  fi

  local env_occurrences=$(set +o pipefail && grep -o "$invalid_prefix" "$TOOLKIT_ROOT/config/variables.env" | wc -l | sed 's/ //g')

  if [ "$env_occurrences" -gt 0 ]; then
    echo "Rebranding from ShareLaTeX to Overleaf"
    echo "  Starting with Overleaf CE and Server Pro version 5.0.0 the environment variables will use the Overleaf brand."
    echo "  Previous versions used the ShareLaTeX brand for environment variables."
    echo "  Your config/variables.env has $env_occurrences entries matching '$invalid_prefix', expected prefix '$expected_prefix'."
    echo "  Please align your config/version with the naming scheme of variables in config/variables.env."
    if [[ ! "$IMAGE_VERSION_MAJOR" -lt 5 ]]; then
      echo "  You can migrate your config/variables.env to use the Overleaf brand by running:"
      echo ""
      echo "    toolkit$ bin/rename-env-vars-5-0"
      echo ""
    fi
    exit 1
  fi

  if [[ ! "$IMAGE_VERSION_MAJOR" -lt 5 ]]; then
    if grep -q -e 'TEXMFVAR=/var/lib/sharelatex/tmp/texmf-var' "$TOOLKIT_ROOT/config/variables.env"; then
      echo "Rebranding from ShareLaTeX to Overleaf"
      echo "  The 'TEXMFVAR' override is not needed since Server Pro/Overleaf CE version 3.2 (August 2022) and it conflicts with the rebranded paths."
      echo "  Please remove the following entry from your config/variables.env:"
      echo ""
      echo "    TEXMFVAR=/var/lib/sharelatex/tmp/texmf-var"
      echo ""
      exit 1
    fi
  fi
}

function read_variable() {
  local name=$1
  grep -E "^$name=" "$TOOLKIT_ROOT/config/variables.env" \
  | sed -r "s/^$name=([\"']?)(.+)\1\$/\2/"
}

function read_configuration() {
  local name=$1
  grep -E "^$name=" "$TOOLKIT_ROOT/config/overleaf.rc" \
  | sed -E "s/^$name=([\"']?)(.+)\1\$/\2/"
}

# Returns 0 if podman runtime is available (podman binary or docker shim)
is_podman() {
  # Without a podman binary, the runtime cannot be Podman.
  command -v podman &>/dev/null || return 1

  # A podman binary may sit on PATH next to a Docker runtime, so if a docker
  # CLI is present, trust what it actually talks to.
  if command -v docker &>/dev/null; then
    docker version 2>/dev/null | grep -qi podman
    return
  fi

  return 0
}

# Check for quay.io login credentials.
# Sets: QUAY_LOGIN_STATUS ("true" or "false")
#       QUAY_LOGIN_USER (username if found, empty otherwise)
check_quay_login() {
  QUAY_LOGIN_STATUS=false
  QUAY_LOGIN_USER=""

  # Try podman --get-login first
  if command -v podman &>/dev/null; then
    QUAY_LOGIN_USER=$(podman login quay.io --get-login 2>/dev/null) || true
    if [[ -n "$QUAY_LOGIN_USER" ]]; then
      QUAY_LOGIN_STATUS=true
      return
    fi
  fi

  # Fall back to checking auth config files
  local auth_file
  for auth_file in \
    "$HOME/.config/containers/auth.json" \
    "$HOME/.docker/config.json" \
    "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/containers/auth.json"; do
    if [[ -f "$auth_file" ]] && grep -q "quay.io" "$auth_file" 2>/dev/null; then
      QUAY_LOGIN_STATUS=true
      local auth_b64
      auth_b64=$(awk '/"quay.io"/{f=1} f&&/"auth"/{gsub(/.*"auth": *"/,""); gsub(/".*/,""); print; exit}' "$auth_file" 2>/dev/null) || true
      if [[ -n "$auth_b64" ]]; then
        QUAY_LOGIN_USER=$(printf '%s' "$auth_b64" | base64 -d 2>/dev/null | cut -d: -f1) || true
      fi
      return
    fi
  done
}

resolve_socket_path() {
  RESOLVED_SOCKET_PATH=""

  if [[ -f "$TOOLKIT_ROOT/config/overleaf.rc" ]]; then
    # shellcheck disable=SC1090
    source "$TOOLKIT_ROOT/config/overleaf.rc"
  fi

  if [[ -n "${DOCKER_SOCKET_PATH:-}" ]]; then
    RESOLVED_SOCKET_PATH="$DOCKER_SOCKET_PATH"
  elif [[ -n "${DOCKER_HOST:-}" ]]; then
    RESOLVED_SOCKET_PATH="${DOCKER_HOST#unix://}"
  elif [[ -S "/var/run/docker.sock" ]]; then
    RESOLVED_SOCKET_PATH="/var/run/docker.sock"
  else
    local runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    if [[ -S "$runtime_dir/podman/podman.sock" ]]; then
      RESOLVED_SOCKET_PATH="$runtime_dir/podman/podman.sock"
    fi
  fi
}

test_socket_ping_host() {
  local socket_path="$1"
  SOCKET_PING_HOST_OK=false
  SOCKET_PING_HOST_OUTPUT="socket not found"

  if [[ ! -S "$socket_path" ]]; then
    return
  fi

  if ! command -v curl &>/dev/null; then
    SOCKET_PING_HOST_OUTPUT="curl not available"
    return
  fi

  SOCKET_PING_HOST_OUTPUT=$(curl -s --max-time 3 --unix-socket "$socket_path" http://localhost/_ping 2>&1) || true
  if [[ "$SOCKET_PING_HOST_OUTPUT" == "OK" ]]; then
    SOCKET_PING_HOST_OK=true
  fi
}

test_socket_ping_container() {
  local docker_cmd="${1:-docker}"
  SOCKET_PING_CONTAINER_OK=false
  SOCKET_PING_CONTAINER_OUTPUT="sharelatex not running"

  if $docker_cmd ps --format '{{.Names}}' 2>/dev/null | grep -qx sharelatex; then
    SOCKET_PING_CONTAINER_OUTPUT=$($docker_cmd exec sharelatex sh -c 'curl -s --max-time 3 --unix-socket /var/run/docker.sock http://localhost/_ping 2>&1') || true
    if [[ "$SOCKET_PING_CONTAINER_OUTPUT" == "OK" ]]; then
      SOCKET_PING_CONTAINER_OK=true
    fi
  fi
}

get_seccomp_expected_path() {
  local version="${IMAGE_VERSION:-}"
  if [[ -z "$version" ]]; then
    version="$(head -n 1 "$TOOLKIT_ROOT/config/version" 2>/dev/null)"
  fi
  echo "$TOOLKIT_ROOT/config/seccomp/$version/clsi-profile.json"
}

check_seccomp_config() {
  local seccomp_path
  seccomp_path=$(get_seccomp_expected_path)
  local ve="$TOOLKIT_ROOT/config/variables.env"

  SECCOMP_FILE_EXISTS=false
  SECCOMP_ENV_MATCHES=false
  SECCOMP_ENV_VALUE=""

  if [[ -f "$seccomp_path" ]]; then
    SECCOMP_FILE_EXISTS=true
  fi

  if [[ -f "$ve" ]]; then
    SECCOMP_ENV_VALUE=$(grep "^SECCOMP_PROFILE=" "$ve" 2>/dev/null | tail -1 | sed 's/^SECCOMP_PROFILE=//; s/["'\'']//g') || true
    if [[ "$SECCOMP_ENV_VALUE" == "$seccomp_path" ]]; then
      SECCOMP_ENV_MATCHES=true
    fi
  fi
}

SECCOMP_IMAGE_PATH=/overleaf/services/clsi/seccomp/clsi-profile.json

# Extracts the seccomp profile from $1 (image) into $2 (dest path) using podman.
# Returns 0 on success, 1 if the profile isn't found in the image, 2 if the
# image couldn't be used to create a container.
extract_seccomp_profile_from_image() {
  local image="$1" dest="$2"
  local cid

  cid="$(podman create "$image" 2>/dev/null)" || return 2

  mkdir -p "$(dirname "$dest")"
  if podman cp "$cid:$SECCOMP_IMAGE_PATH" "$dest" 2>/dev/null; then
    podman rm -f "$cid" >/dev/null 2>&1 || true
    return 0
  else
    podman rm -f "$cid" >/dev/null 2>&1 || true
    return 1
  fi
}

# Ensures the seccomp profile for the current $IMAGE is extracted to
# config/seccomp/<version>/clsi-profile.json and SECCOMP_PROFILE is set in
# variables.env. Requires $IMAGE and $TOOLKIT_ROOT to be set by the caller.
# No-op unless running Server Pro with sibling containers on Podman.
ensure_seccomp_profile() {
  [[ "${SERVER_PRO:-false}" == "true" ]] || return 0
  [[ "${SIBLING_CONTAINERS_ENABLED:-false}" == "true" ]] || return 0
  is_podman || return 0

  local seccomp_path
  seccomp_path="$(get_seccomp_expected_path)"

  if [[ ! -f "$seccomp_path" ]]; then
    if ! podman image exists "$IMAGE" && ! podman pull "$IMAGE"; then
      echo "WARNING: could not pull $IMAGE to extract the seccomp profile. Run 'bin/podman-setup --apply' once the image is available." >&2
      return 1
    fi
    echo "Extracting seccomp profile from $IMAGE..."
    if extract_seccomp_profile_from_image "$IMAGE" "$seccomp_path"; then
      echo "Extracted seccomp profile to $seccomp_path"
    else
      echo "WARNING: seccomp profile not found at $SECCOMP_IMAGE_PATH in $IMAGE. Sandboxed compiles may not work; run 'bin/podman-setup' for details." >&2
      return 1
    fi
  fi

  local ve="$TOOLKIT_ROOT/config/variables.env"
  if ! grep -q "^SECCOMP_PROFILE=${seccomp_path}$" "$ve" 2>/dev/null; then
    if grep -q "^SECCOMP_PROFILE=" "$ve" 2>/dev/null; then
      sed -i "s|^SECCOMP_PROFILE=.*|SECCOMP_PROFILE=${seccomp_path}|" "$ve"
    else
      echo "SECCOMP_PROFILE=${seccomp_path}" >> "$ve"
    fi
    echo "Set SECCOMP_PROFILE=${seccomp_path} in config/variables.env"
  fi
}

SELINUX_MODULE_NAME="podman_socket_clsi"
SELINUX_MANAGED_LABEL="sharelatex_t"
SELINUX_MODES=(managed custom disable none)
SELINUX_RULES=(
  "container_runtime_t unix_stream_socket connectto"
  "user_tmp_t sock_file write"
  "user_tmp_t sock_file getattr"
  "container_runtime_t fifo_file setattr"
  "self netlink_audit_socket nlmsg_relay"
)

check_selinux_module() {
  local sudo_cmd="${1:-sudo}"
  local modules
  SELINUX_MODULE_LOADED=false

  if modules=$($sudo_cmd semodule -l 2>/dev/null); then
    if grep -q "^${SELINUX_MODULE_NAME}" <<< "$modules"; then
      SELINUX_MODULE_LOADED=true
    fi
    return 0
  fi

  # listing modules needs privileges, the type the module defines is equivalent
  if selinux_label_valid "$SELINUX_MANAGED_LABEL"; then
    SELINUX_MODULE_LOADED=true
  fi
}

selinux_access_allowed() {
  local src="$1" target="$2" class="$3" perm="$4"
  local index bit requested role allowed

  index=$(cat "/sys/fs/selinux/class/${class}/index" 2>/dev/null) || return 2
  bit=$(cat "/sys/fs/selinux/class/${class}/perms/${perm}" 2>/dev/null) || return 2
  requested=$(( 1 << (bit - 1) ))

  for role in system_r object_r; do
    exec 3<>/sys/fs/selinux/access || return 2
    if printf 'system_u:system_r:%s:s0 system_u:%s:%s:s0 %s %s' \
        "$src" "$role" "$target" "$index" "$requested" >&3 2>/dev/null; then
      read -r allowed _ <&3
      exec 3>&-
      (( 0x${allowed:-0} & requested )) && return 0
      return 1
    fi
    exec 3>&-
  done

  return 2
}

selinux_enforce_mode() {
  local mode="Disabled"
  command -v getenforce &>/dev/null && mode="$(getenforce 2>/dev/null || echo Disabled)"
  echo "$mode"
}

# Returns 0 if the type exists in the loaded policy, 1 if it does not,
# 2 if the policy cannot be queried
selinux_label_valid() {
  local label="$1"

  [[ "$label" =~ ^[a-zA-Z0-9_.-]+$ ]] || return 1
  [[ -w /sys/fs/selinux/context ]] || return 2

  # the kernel rejects a context whose type is not in the loaded policy
  printf 'system_u:system_r:%s:s0' "$label" > /sys/fs/selinux/context 2>/dev/null
}

# Resolves SELINUX_MODE/SELINUX_LABEL, which only apply to a Server Pro podman
# deployment with sibling containers and SELinux enabled.
# Sets: SELINUX_MODE, SELINUX_LABEL (empty unless a label is applied),
#       SELINUX_SECURITY_OPT (empty when no security_opt should be applied),
#       SELINUX_ENFORCE_MODE, SELINUX_APPLIES, SELINUX_CONFIG_ERROR
check_selinux_config() {
  SELINUX_MODE="${SELINUX_MODE:-disable}"
  SELINUX_LABEL="${SELINUX_LABEL:-}"
  SELINUX_SECURITY_OPT=""
  SELINUX_CONFIG_ERROR=""
  SELINUX_APPLIES=false
  SELINUX_ENFORCE_MODE="$(selinux_enforce_mode)"

  case "$SELINUX_MODE" in
    managed) SELINUX_LABEL="$SELINUX_MANAGED_LABEL" ;;
    custom) ;;
    disable|none) SELINUX_LABEL="" ;;
    *)
      SELINUX_CONFIG_ERROR="invalid SELINUX_MODE '$SELINUX_MODE' in config/overleaf.rc, expected one of: ${SELINUX_MODES[*]}"
      SELINUX_LABEL=""
      ;;
  esac

  [[ -z "$SELINUX_CONFIG_ERROR" ]] || return 0
  [[ "${SERVER_PRO:-false}" == "true" ]] || return 0
  [[ "${SIBLING_CONTAINERS_ENABLED:-false}" == "true" ]] || return 0
  is_podman || return 0
  [[ "$SELINUX_ENFORCE_MODE" != "Disabled" ]] || return 0

  SELINUX_APPLIES=true

  local status=0
  case "$SELINUX_MODE" in
    managed)
      # the managed type only exists once the policy module is installed
      selinux_label_valid "$SELINUX_LABEL" || return 0
      SELINUX_SECURITY_OPT="label=type:$SELINUX_LABEL"
      ;;
    custom)
      if [[ -z "$SELINUX_LABEL" ]]; then
        SELINUX_CONFIG_ERROR="SELINUX_MODE=custom requires SELINUX_LABEL to be set in config/overleaf.rc"
        return 0
      fi
      selinux_label_valid "$SELINUX_LABEL" || status=$?
      if [[ "$status" -eq 1 ]]; then
        SELINUX_CONFIG_ERROR="SELINUX_LABEL '$SELINUX_LABEL' is not a valid SELinux type in the loaded policy"
        return 0
      fi
      SELINUX_SECURITY_OPT="label=type:$SELINUX_LABEL"
      ;;
    disable)
      SELINUX_SECURITY_OPT="label=disable"
      ;;
  esac

  return 0
}

check_selinux_rules() {
  local src="${1:-$SELINUX_MANAGED_LABEL}"
  SELINUX_RULES_OK=true
  SELINUX_MISSING_RULES=()

  local rule target class perm

  if ! selinux_label_valid "$src"; then
    # the type is not in the loaded policy, so none of its rules can be present
    SELINUX_RULES_OK=false
    SELINUX_MISSING_RULES=("${SELINUX_RULES[@]/#/$src }")
    return 0
  fi

  for rule in "${SELINUX_RULES[@]}"; do
    read -r target class perm <<< "$rule"
    [[ "$target" == "self" ]] && target="$src"

    selinux_access_allowed "$src" "$target" "$class" "$perm" && continue

    SELINUX_RULES_OK=false
    SELINUX_MISSING_RULES+=("$src $rule")
  done

  return 0
}

# Redact known sensitive values from configuration read on stdin.
# Works on env files (overleaf.rc, variables.env); pass "yaml" for YAML.
# Non-empty YAML flow collections are masked entirely. Rules:
#   - values of keys whose name looks sensitive (password, secret, token, ...)
#     are masked entirely, unless the key holds a path or the value is a boolean
#   - PEM blocks are masked, wherever they appear
#   - credentials in URLs (scheme://user:pass@host) are masked
#   - long base64/hex strings are masked
# Masked values are replaced with [REDACTED]; empty values are left as-is so
# it is still possible to tell whether a setting is set.
function redact_stream() {
  LC_ALL=C awk -v format="${1:-text}" '
    function is_sensitive_key(key,    k) {
      k = toupper(key)
      if (k ~ /(_PATH|_PATHS|_FILE|_DIR|_ENABLED)$/) return 0
      if (k ~ /_(USER|USERNAME)$/) return 1
      if (k ~ /PASS|SECRET|TOKEN|PRIVATE|CREDENTIAL|COOKIE|SIGNATURE|ACCESS_KEY|API_KEY/) return 1
      if (k ~ /(^|_)KEY(_|$)/ || k == "KEY") return 1
      return 0
    }

    # The quote character if s starts a quoted scalar that is not closed on this line
    function open_quote(s,    q) {
      q = substr(s, 1, 1)
      if ((q == "\"" || q == "'\''") && closing_quote(s, q, 2) == 0) return q
      return ""
    }

    function indent_of(s) {
      match(s, /^[ \t]*/)
      return RLENGTH
    }

    function closing_quote(s, q, start,    i, c) {
      for (i = start; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (q == "\"" && c == "\\") {
          i++
        } else if (c == q) {
          if (format == "yaml" && q == "'\''" && substr(s, i + 1, 1) == q) {
            i++
          } else {
            return i
          }
        }
      }
      return 0
    }

    # A { or [ only opens a YAML flow collection at the start of a value: at the
    # start of the line, or after "key:", "- " or "? ", and after whitespace.
    # Anywhere else it is plain text, e.g. ${OVERLEAF_DATA_PATH} or (uid={{username}}).
    function starts_flow(s, i,    pre) {
      if (i == 1) return 1
      if (substr(s, i - 1, 1) !~ /[ \t]/) return 0
      pre = substr(s, 1, i - 1)
      sub(/[ \t]+$/, "", pre)
      return pre == "" || pre ~ /(^|[ \t])[-?]$/ || pre ~ /:$/
    }

    # Mask whole flow collections rather than guessing at their nested keys.
    function redact_yaml_flow(s,    out, i, c, pair, empty) {
      out = ""
      if (flow_depth == 0) yaml_quote = ""
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (yaml_quote != "") {
          if (yaml_quote == "\"" && c == "\\") {
            if (flow_depth == 0) out = out c substr(s, i + 1, 1)
            i++
            continue
          }
          if (c == yaml_quote) {
            if (c == "'\''" && substr(s, i + 1, 1) == c) {
              if (flow_depth == 0) out = out c c
              i++
              continue
            }
            yaml_quote = ""
          }
          if (flow_depth == 0) out = out c
          continue
        }
        if (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[ \t]/)) {
          if (flow_depth == 0) out = out substr(s, i)
          break
        }
        if (c == "\"" || c == "'\''") {
          yaml_quote = c
          if (flow_depth == 0) out = out c
        } else if ((c == "{" || c == "[") && (flow_depth > 0 || starts_flow(s, i))) {
          if (flow_depth == 0) {
            empty = substr(s, i)
            if (match(empty, /^(\{[ \t]*\}|\[[ \t]*\])/)) {
              out = out substr(empty, 1, RLENGTH)
              i += RLENGTH - 1
              continue
            }
            out = out "[REDACTED]"
          }
          flow_stack = flow_stack c
          flow_depth++
        } else if (flow_depth > 0 && (c == "}" || c == "]")) {
          pair = substr(flow_stack, flow_depth, 1) c
          if (pair != "{}" && pair != "[]") {
            print "ERROR: mismatched YAML flow collection while redacting" > "/dev/stderr"
            exit 1
          }
          flow_depth--
          flow_stack = substr(flow_stack, 1, flow_depth)
        } else if (flow_depth == 0) {
          out = out c
        }
      }
      return out
    }

    # Mask PEM blocks. Sets in_pem when a block is still open at end of line.
    function redact_pem(s,    out, rest, p) {
      out = ""
      rest = s
      while ((p = index(rest, "-----BEGIN ")) > 0) {
        out = out substr(rest, 1, p - 1) "[REDACTED]"
        rest = substr(rest, p + 11)
        if (match(rest, /-----END [^-]*-----/)) {
          rest = substr(rest, RSTART + RLENGTH)
        } else {
          in_pem = 1
          return out
        }
      }
      return out rest
    }

    function is_ipv4(h) {
      return h ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/
    }

    # Mask dotted host names (not IP addresses, which have their own rule)
    function redact_hostnames(s,    out, rest, h) {
      out = ""
      rest = s
      while (match(rest, /[A-Za-z0-9_-]+(\.[A-Za-z0-9_-]+)+/)) {
        h = substr(rest, RSTART, RLENGTH)
        out = out substr(rest, 1, RSTART - 1) (is_ipv4(h) ? h : "[REDACTED]")
        rest = substr(rest, RSTART + RLENGTH)
      }
      return out rest
    }

    # In scheme://user:pass@host:port/path mask the user, the password and the host
    # name. Hosts without a dot (e.g. mongo, redis, sharelatex) are kept.
    function redact_urls(s,    out, rest, scheme, auth, tail, at, end) {
      out = ""
      rest = s
      while (match(rest, /[A-Za-z][A-Za-z0-9+.-]*:\/\//)) {
        scheme = substr(rest, RSTART, RLENGTH)
        out = out substr(rest, 1, RSTART - 1) scheme
        rest = substr(rest, RSTART + RLENGTH)
        match(rest, /^[^\/ \t"'\''?#]*/)
        auth = substr(rest, 1, RLENGTH)
        rest = substr(rest, RLENGTH + 1)
        at = 0
        for (end = length(auth); end > 0; end--) {
          if (substr(auth, end, 1) == "@") { at = end; break }
        }
        if (at > 0) {
          out = out (substr(auth, 1, at - 1) ~ /:/ ? "[REDACTED]:[REDACTED]@" : "[REDACTED]@")
          auth = substr(auth, at + 1)
        }
        out = out redact_hostnames(auth)
      }
      return out rest
    }

    # Mask e-mail addresses
    function redact_emails(s,    out, rest) {
      out = ""
      rest = s
      while (match(rest, /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+/)) {
        out = out substr(rest, 1, RSTART - 1) "[REDACTED]"
        rest = substr(rest, RSTART + RLENGTH)
      }
      return out rest
    }

    # Mask IPv4 addresses, except loopback and 0.0.0.0 which are useful for support
    function redact_ips(s,    out, rest, ip, before, after, n, o, ok, i) {
      out = ""
      rest = s
      while (match(rest, /[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+/)) {
        ip = substr(rest, RSTART, RLENGTH)
        before = substr(rest, RSTART - 1, RSTART > 1 ? 1 : 0)
        after = substr(rest, RSTART + RLENGTH, 1)
        ok = (before !~ /[0-9.]/ && after !~ /[0-9]/ && !(after == "." && substr(rest, RSTART + RLENGTH + 1, 1) ~ /[0-9]/))
        n = split(ip, o, ".")
        for (i = 1; i <= n; i++) if (o[i] + 0 > 255) ok = 0
        if (ip ~ /^127\./ || ip == "0.0.0.0") ok = 0
        out = out substr(rest, 1, RSTART - 1) (ok ? "[REDACTED]" : ip)
        rest = substr(rest, RSTART + RLENGTH)
      }
      return out rest
    }

    # Mask long base64 (>= 40 chars, mixed case and digits) and hex (>= 32 chars) strings.
    function redact_long_tokens(s,    out, rest, t, before) {
      out = ""
      rest = s
      while (match(rest, /[A-Za-z0-9+\/=_-]+/)) {
        t = substr(rest, RSTART, RLENGTH)
        before = out substr(rest, 1, RSTART - 1)
        if (t ~ /^\// || before ~ /:\/\/[^ \t]*$/) {
          # absolute path or part of a URL
        } else if ((RLENGTH >= 32 && t ~ /^[0-9A-Fa-f]+$/ && before !~ /sha256:$/) \
            || (RLENGTH >= 40 && t ~ /[A-Z]/ && t ~ /[a-z]/ && t ~ /[0-9]/ && t !~ /\/\//)) {
          t = "[REDACTED]"
        }
        out = before t
        rest = substr(rest, RSTART + RLENGTH)
      }
      return out rest
    }

    BEGIN {
      in_pem = 0
      in_quote = ""
      block_indent = -1
      literal_indent = -1
      pending_prefix = ""
      flow_depth = 0
      yaml_quote = ""
      yaml_ml_quote = ""
    }

    {
      line = $0
      ml_text = 0
      flow_continuation = flow_depth > 0
      if (flow_continuation) {
        line = redact_yaml_flow(line)
        if (line ~ /^[ \t]*$/) next
      }

      # Continuation of a multi-line value that is being masked
      if (in_pem) {
        if (match(line, /-----END [^-]*-----/)) {
          in_pem = 0
          line = substr(line, RSTART + RLENGTH)
          if (line == "") next
        } else {
          next
        }
      }
      if (in_quote != "") {
        if (closing_quote(line, in_quote, 1) > 0) in_quote = ""
        next
      }
      if (block_indent >= 0) {
        if (line ~ /^[ \t]*$/ || indent_of(line) > block_indent \
            || (block_sequence && indent_of(line) == block_indent && line ~ /^[ \t]*-([ \t]|$)/)) {
          if (block_nested && !flow_continuation) redact_yaml_flow(line)
          next
        }
        block_indent = -1
      }
      if (pending_prefix != "") {
        if (line ~ /^[ \t]*(#.*)?$/) next
        if (indent_of(line) > pending_indent \
            || (pending_sequence && indent_of(line) == pending_indent && line ~ /^[ \t]*-([ \t]|$)/)) {
          print pending_prefix (pending_prefix ~ /[ \t]$/ ? "" : " ") "[REDACTED]"
          block_indent = pending_indent
          block_sequence = pending_sequence
          block_nested = 1
          pending_prefix = ""
          redact_yaml_flow(line)
          next
        }
        print pending_prefix pending_value
        pending_prefix = ""
      }

      # Continuation of a quoted YAML scalar that spans several lines: plain text,
      # so { and [ in it (e.g. JSON in a single-quoted string) are not collections
      if (format == "yaml" && yaml_ml_quote != "") {
        ml_text = 1
        if (closing_quote(line, yaml_ml_quote, 1) > 0) yaml_ml_quote = ""
      }

      literal_content = literal_indent >= 0 && (line ~ /^[ \t]*$/ || indent_of(line) > literal_indent)
      if (!literal_content) literal_indent = -1
      if (format == "yaml" && !flow_continuation && !literal_content && !ml_text) line = redact_yaml_flow(line)

      # KEY=value, export KEY=value, # KEY=value, - KEY=value, KEY: value
      if (!ml_text && match(line, /^[ \t]*(#[ \t]*)?(export[ \t]+)?(-[ \t]+)?["'\'']?[A-Za-z_][A-Za-z0-9_.-]*["'\'']?[ \t]*(=|:[ \t]|:$)/)) {
        prefix = substr(line, 1, RLENGTH)
        value = substr(line, RLENGTH + 1)
        key = prefix
        sub(/^[ \t]*(#[ \t]*)?(export[ \t]+)?(-[ \t]+)?["'\'']?/, "", key)
        sub(/["'\'']?[ \t]*(=|:[ \t]|:)$/, "", key)
        v = value
        sub(/^[ \t]+/, "", v)
        sub(/[ \t]+$/, "", v)

        if (format == "yaml" && v ~ /^[|>][-+0-9]*([ \t]+#.*)?$/) {
          literal_indent = indent_of(line)
        }

        if (format == "yaml" && prefix ~ /:[ \t]*$/ && is_sensitive_key(key) \
            && (v == "" || v ~ /^#/)) {
          pending_prefix = prefix
          pending_value = v ~ /^#/ ? "[REDACTED]" : value
          pending_indent = indent_of(line)
          pending_sequence = prefix !~ /^[ \t]*-/
          next
        }

        if (is_sensitive_key(key) && v != "" && v != "\"\"" && v != "'\'''\''" \
            && tolower(v) !~ /^["'\'']?(true|false)["'\'']?$/) {
          if (format == "yaml" && prefix ~ /:[ \t]*$/) {
            block_indent = indent_of(line)
            block_sequence = 0
            block_nested = 0
          }
          q = substr(v, 1, 1)
          if ((q == "\"" || q == "'\''") && closing_quote(v, q, 2) == 0) {
            in_quote = q
          } else if (index(v, "-----BEGIN ") > 0 && v !~ /-----END [^-]*-----/) {
            in_pem = 1
          }
          print prefix (prefix ~ /:[ \t]*$/ && prefix !~ /[ \t]$/ ? " " : "") "[REDACTED]"
          next
        }
        if (format == "yaml" && prefix ~ /:[ \t]*$/) yaml_ml_quote = open_quote(v)
      } else {
        prefix = ""
        key = ""
        value = line
        if (format == "yaml" && !ml_text && line ~ /^[ \t]*-[ \t]+["'\'']/) {
          v = line
          sub(/^[ \t]*-[ \t]+/, "", v)
          yaml_ml_quote = open_quote(v)
        }
      }

      value = redact_pem(value)
      value = redact_urls(value)
      value = redact_emails(value)
      value = redact_ips(value)
      if (toupper(key) ~ /(HOST|HOSTNAME|DOMAIN|DOMAINS)$/) value = redact_hostnames(value)
      value = redact_long_tokens(value)
      print prefix value
    }

    END {
      if (pending_prefix != "") print pending_prefix pending_value
      if (flow_depth > 0) {
        print "ERROR: unterminated YAML flow collection while redacting" > "/dev/stderr"
        exit 1
      }
    }
  '
}
