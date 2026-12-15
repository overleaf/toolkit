# Configuration Overview

This document describes the configuration files that are used to configure the Overleaf Toolkit.


## Configuration File Location

All user-owned configuration files are found in the `config/` directory.
This directory is excluded from the git revision control system, so it will not be changed by updating the toolkit code. The toolkit will not change any data in the `config/` directory without your permission.

Note that changes to the configuration files will not be automatically applied
to existing containers, even if the container is stopped and restarted (with
`bin/stop` and `bin/start`). To apply the changes, run `bin/up`, and
`docker compose` will automatically apply the configuration changes to a new
container. (Or, run `bin/up -d`, if you prefer to not attach to the docker logs)


## Initializing the Configuration

Run `bin/init` to initialize a new configuration, with sensible defaults.
This script will not over-write any existing configuration files.


## Backing Up Your Configuration

Use the `bin/backup-config` script to make a backup of your configuration files.
For example:

```sh
bin/backup-config -m zip ~/overleaf-config-backup.zip
```

**IMPORTANT**: Note that the backup contains your passwords, secrets and private keys. **Do not share it**.


## Sharing Your Configuration With Support

Use the `bin/redacted-config` script to create a copy of your configuration that can be shared with Overleaf Support:

```sh
bin/redacted-config
```

This writes an `overleaf-config-redacted-<timestamp>.zip` file to the current directory, or a `.tar.gz` archive if `zip` is unavailable (use `-o` to choose another directory, or `-d` to write a directory instead of an archive). The bundle contains:

- `overleaf.rc`, `variables.env`, `version` and `docker-compose.override.yml`, if present
- `docker-compose.config.yml`, the output of `bin/docker-compose config` (skip it with `-n`). If the command fails, the bundle contains a failure notice instead; diagnostic output is excluded because it can contain secrets.
- `nginx/certs.txt`, a description of the TLS certificates and private keys (subject, issuer, expiry, fingerprints and whether the key matches the certificate). The certificates and keys themselves are never copied.
- `REDACTION_REPORT.txt`, a summary of what was included and redacted, and which files in `config/` were left out

The following values are replaced with `[REDACTED]`:

- **Sensitive settings.** The value of any setting whose name contains `PASS`, `SECRET`, `TOKEN`, `PRIVATE`, `CREDENTIAL`, `COOKIE`, `SIGNATURE`, `ACCESS_KEY` or `API_KEY`, or contains `KEY` as a separate word (for example `OVERLEAF_EMAIL_AWS_SES_SECRET_KEY`).
- **Usernames.** The value of any setting whose name ends in `_USER` or `_USERNAME` (for example `OVERLEAF_EMAIL_SMTP_USER`), and the user part of credentials in URLs.
- **Credentials in URLs.** The user and password in `scheme://user:password@host`.
- **Private keys and certificates.** Any PEM block (`-----BEGIN ...-----`), wherever it appears.
- **Long random-looking strings.** Hexadecimal strings of 32 characters or more, and base64-like strings of 40 characters or more that mix upper case, lower case and digits. Absolute paths and the paths of URLs are not treated as random strings.
- **E-mail addresses.** Anywhere they appear.
- **IPv4 addresses.** Anywhere they appear, except loopback addresses (`127.x.x.x`) and `0.0.0.0`.
- **Domain names.** Host names that contain a dot, when they appear in a URL (`https://overleaf.example.com/...`) or in the value of a setting whose name ends in `HOST`, `HOSTNAME` or `DOMAIN`.
- **YAML flow collections.** In YAML files, non-empty `{...}` and `[...]` values are redacted in full, including non-sensitive entries, rather than trying to identify individual secrets inside them. A bracket in the middle of a text value (such as `${OVERLEAF_DATA_PATH}` or `(uid={{username}})`) or inside a quoted string is not a flow collection and is kept.
- **Nested YAML values.** Everything nested under a sensitive YAML key is redacted together.

The following are **not** redacted:

- Empty values, so it is still possible to tell whether a setting is set.
- Boolean values (`true` / `false`).
- Settings whose name ends in `_PATH`, `_PATHS`, `_FILE`, `_DIR` or `_ENABLED`, even if the name looks sensitive (for example `TLS_PRIVATE_KEY_PATH`). Paths are only redacted if they match one of the patterns above.
- Host names without a dot (such as `mongo` or `sharelatex`), and container image names (such as `quay.io/sharelatex/texlive-full:2024.1`).
- LDAP settings such as the search base and bind DN, because they cannot be identified reliably. Only the bind credentials are redacted.

Some files are excluded entirely rather than redacted:

- TLS certificates and private keys. Only a description of them is included (`nginx/certs.txt`).
- Raw nginx configuration, because nginx directives can contain credentials that cannot be reliably identified by these patterns.

The redaction is based on known patterns, so please review the bundle before sending it. In particular, if you have defined non-standard environment variables in your configuration (for example custom settings with names that do not look sensitive), check the content of the resulting files for secrets.


## The `overleaf.rc` File

The `config/overleaf.rc` file is the most important contains the most important "top level" configuration in the toolkit. It contains statements that set variables, in the format `VARIABLE_NAME=value`.


See [The full specification](./overleaf-rc.md) for more details on the supported options.

Note: we recommend that you re-create the docker containers after changing anything in `overleaf.rc` or `variables.env`, by running `bin/docker-compose down`, followed by `bin/up`


## The `variables.env` File

The `config/variables.env` file contains environment variables that are loaded into the overleaf docker container, and used to configure the overleaf microservices. These include the name of the application, as displayed in the header of the web interface, settings for sending emails, and settings for using LDAP with Server Pro.


## The `version` File

The `config/version` file contains the version number of the docker images that will be used to create the running instance of Overleaf.


## The `docker-compose.override.yml` File

If present, the `config/docker-compose.override.yml` file will be included in the invocation to `docker compose`. This is useful for overriding configuration specific to docker compose.

See the [docker-compose documentation](https://docs.docker.com/compose/extends/#adding-and-overriding-configuration) for more details.
