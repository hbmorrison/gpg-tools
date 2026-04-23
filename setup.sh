#!/bin/bash

# Public keys to import.

TRUSTED_PUBLIC_KEYS=(
  "4775913995D1E4B179DFA97A01033E1BAB44EAB5"
)

# Trust levels (note that level+1 needs to be used for import-ownertrust).

TRUST_MARGINAL=4
TRUST_FULL=5
TRUST_ULTIMATE=6
DEFAULT_TRUST=${TRUST_FULL}

# Locate the base directory of the repository and sub directories.

THIS_SCRIPT=$(readlink -f $0)
BASE_DIR=$(dirname $THIS_SCRIPT)
ETC_DIR="${BASE_DIR}/etc"

# Common directories.

LOCAL_DIR="${HOME}/.local"
LOCAL_BIN="${LOCAL_DIR}/bin"

# Functions that note progress and feedback success or failure.

GOTO_COLUMN="\\033[74G"
RED='\033[00;31m'
GREEN='\033[00;32m'
YELLOW='\033[00;33m'
CLEAR='\033[00m'

notice () {
  echo -en "${1^} " 1>&2;
}

yes () {
  echo -e "${GOTO_COLUMN}${GREEN}Yes${CLEAR}" 1>&2;
}

no () {
  echo -e "${GOTO_COLUMN}${YELLOW}No${CLEAR}" 1>&2;
  return 1;
}

pass () {
  echo -e "${GOTO_COLUMN}${GREEN}Done${CLEAR}" 1>&2;
}

fail () {
  echo -e "${GOTO_COLUMN}${RED}Failed${CLEAR}" 1>&2;
  [ $# -eq 0 ] && exit 1
  echo -e "${RED}Error:${CLEAR} $@" 1>&2
  exit 1
}

# Windows environment variables.

WIN_APPDATA=$(powershell.exe '$Env:APPDATA' | tr -d '\r')
WIN_LOCALAPPDATA=$(powershell.exe '$Env:LOCALAPPDATA' | tr -d '\r')
WIN_USERPROFILE=$(powershell.exe '$Env:USERPROFILE' | tr -d '\r')

APPDATA=$(wslpath -u "${WIN_APPDATA}")
LOCALAPPDATA=$(wslpath -u "${WIN_LOCALAPPDATA}")
USERPROFILE=$(wslpath -u "${WIN_USERPROFILE}")

# Windows directories.

WINGET_PACKAGES_DIR="${LOCALAPPDATA}/Microsoft/WinGet/Packages"
GPG_CONFIG_DIR="${APPDATA}/gnupg"
GPG_BIN_DIR="/mnt/c/Program Files/GnuPG/bin"

# Install arguments for winget.

WINGET_INSTALL_ARGS="--silent --accept-package-agreements --accept-source-agreements"

# Required winget packages.

WINGET_PACKAGES=(
  "albertony.npiperelay"
  "GnuPG.Gpg4win"
  "Yubico.YubiKeyManagerCLI"
)

# Required linux packages.

PACKAGES="gpg gpg-agent socat"

# Existing per-user systemd units that must be disabled.

EXISTING_SYSTEMD_UNITS=(
  "gpg-agent.service"
  "gpg-agent.socket"
  "gpg-agent-browser.socket"
  "gpg-agent-extra.socket"
  "gpg-agent-ssh.socket"
  "keyboxd.socket"
)

# New systemd units that relay unix sockets to gpg4win.

SYSTEMD_RELAY_UNITS=(
  "relay-gpg-agent.socket"
  "relay-gpg-agent.extra.socket"
  "relay-gpg-agent.ssh.socket"
  "relay-keyboxd.socket"
  "relay-scdaemon.socket"
  "launch-gpg4win-gpg-agent.service"
  "launch-gpg4win-keyboxd.service"
)

# Winget packages that contain executables that will be symlinked.

SYMLINK_WINGET_PACKAGE_DIRS=(
  "albertony.npiperelay"
)

# Additional Windows apps that require symlinks.

SYMLINK_WINDOWS_APPS=(
  "/mnt/c/Program Files/GnuPG/bin/gpg.exe"
  "/mnt/c/Program Files/GnuPG/bin/gpgconf.exe"
  "/mnt/c/Program Files/Yubico/YubiKey Manager CLI/ykman.exe"
  "/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
)

# Make sure sudo has valid credentials.

notice "checking whether user has sudo access"

if [ ! -z ${SUDO} ]
then
  if sudo -n /bin/true 2>/dev/null
  then
    yes
  else
    no
    sudo -v
    notice "confirming that user has sudo access"
    sudo -n /bin/true 2>/dev/null && yes || fail "no sudo access"
  fi
fi

# Update and install required packages.

notice "installing required packages"

$SUDO apt update -y \
 &>/dev/null || fail "could not update package lists"

$SUDO apt install -y --no-install-recommends $PACKAGES \
 &>/dev/null && pass || fail "could not install required packages"

# Install required winget packages.

for PACKAGE in "${WINGET_PACKAGES[@]}"
do

  notice "checking whether ${PACKAGE,,} is installed"

  if winget.exe list --exact --id "${PACKAGE}" &>/dev/null
  then
    yes
  else
    no
    notice "installing ${PACKAGE,,}"
    winget.exe install ${WINGET_INSTALL_ARGS} --id "${PACKAGE}" \
     &>/dev/null && pass || fail "could not install ${PACKAGE,,}"
  fi
done

# Create directories.

notice "creating directories in ${HOME}"

for DIR in $(cd $BASE_DIR; find . -type d -not -path "."  | sed  's#^./##')
do
  case $DIR in

    # Ignore the git directory.

    \.git) ;;
    \.git/*) ;;

    # Ignore the etc directory.

    etc) ;;
    etc/*) ;;


    # Create other directories under the home directory.

    *)
      if [ ! -d "${HOME}/.${DIR}" ]
      then
        mkdir "${HOME}/.${DIR}" &>/dev/null \
         || fail "could not create directory .${DIR} in ${HOME}"
      fi
      ;;
  esac
done

pass

# Copy files.

notice "copying files into ${HOME}"

for ITEM in $(cd $BASE_DIR; find . -type f  | sed  's#^./##')
do
  case $ITEM in

    # Ignore the git files.

    \.git/*) ;;
    \.git*) ;;

    # Ignore the files in the etc directory.

    etc/*) ;;

    # Ignore the README and the setup script.

    README.md) ;;
    setup.sh) ;;

    # Copy everything else.

    *)
      cp $BASE_DIR/$ITEM "$HOME/.${ITEM}" &>/dev/null \
       || fail "could not copy ${ITEM} into ${HOME}" ;;
  esac
done

pass

# Reload systemd.

notice "reloading systemd"

systemctl --user daemon-reload \
 &>/dev/null && pass || fail "could not reload systemd"

# Shut down the local gpg-agent which may have started in the background.

notice "shutting down gpg-agent"

/usr/bin/gpgconf --kill gpg-agent \
 &>/dev/null && pass || fail "could not shut down gpg-agent"

# Mask existing agent sockets and services.

notice "masking existing systemd units"

for UNIT in "${EXISTING_SYSTEMD_UNITS[@]}"
do
  systemctl --user mask ${UNIT} \
   &>/dev/null || fail "could not mask ${UNIT}"
done

pass

# Stop any relay sockets that might already be in place from a previous install.

notice "stopping any systemd relay units that are already enabled"

for UNIT in "${SYSTEMD_RELAY_UNITS[@]}"
do
  if systemctl --user status $UNIT &>/dev/null
  then
    systemctl --user stop $UNIT \
     &>/dev/null || fail "could not stop ${UNIT}"
  fi
done

pass

# Remove any leftover unix sockets.

notice "removing leftover unix sockets"

rm -f "${XDG_RUNTIME_DIR}/gnupg/S."* \
 &>/dev/null && pass || fail "could not clear old unix sockets"

# Create symlinks to required windows executables.

notice "creating local symlinks to windows executables"

for PACKAGE in "${SYMLINK_WINGET_PACKAGE_DIRS[@]}"
do

  mapfile -t EXECUTABLES < <( ls -1 "${WINGET_PACKAGES_DIR}/${PACKAGE}"*/*.exe 2>/dev/null )

  for EXE in "${EXECUTABLES[@]}"
  do
    EXE_NAME=$(basename "${EXE}" | sed 's/\s\+/_/g')
    SYMLINK_PATH="${LOCAL_BIN}/${EXE_NAME}"
    ln -fs "${EXE}" "${SYMLINK_PATH}" \
     &>/dev/null || fail "could not symlink ${SYMLINK_PATH}"
  done

done

for EXE in "${SYMLINK_WINDOWS_APPS[@]}"
do

  EXE_NAME=$(basename "${EXE}" | sed 's/\s\+/_/g')
  SYMLINK_PATH="${LOCAL_BIN}/${EXE_NAME}"

  ln -fs "${EXE}" "${SYMLINK_PATH}" \
   &>/dev/null || fail "could not symlink ${SYMLINK_PATH}"

done

pass

# Configure gpg4Win.

notice "copying gpg4win config files"

[ -d "${GPG_CONFIG_DIR}" ] || mkdir "${GPG_CONFIG_DIR}" \
 &>/dev/null || fail "could not create ${GPG_CONFIG_DIR}"

cp -f "${ETC_DIR}/gpg4win/gpg.conf" "${GPG_CONFIG_DIR}/gpg.conf" \
 &>/dev/null || fail "could not copy gpg.conf to ${GPG_CONFIG_DIR}"

cp -f "${ETC_DIR}/gpg4win/gpg-agent.conf" "${GPG_CONFIG_DIR}/gpg-agent.conf" \
 &>/dev/null || fail "could not copy gpg-agent.conf to ${GPG_CONFIG_DIR}"

pass

notice "restarting gpg4win gpg-agent"

"${GPG_BIN_DIR}/gpg-connect-agent.exe" killagent /bye \
 &>/dev/null || fail "could not stop gpg-agent"

"${GPG_BIN_DIR}/gpg-connect-agent.exe" /bye \
 &>/dev/null || fail "could not start gpg-agent"

pass

notice "reloading gpg4win scdaemon"

"${GPG_BIN_DIR}/gpgconf.exe" --reload scdaemon \
 &>/dev/null && pass || fail "could not restart scdaemon"

# Enable systemd units.

notice "enabling and starting systemd relay units"

for UNIT in "${SYSTEMD_RELAY_UNITS[@]}"
do
  systemctl --user enable --now $UNIT \
   &>/dev/null || fail "could not enable ${UNIT}"
done

pass

# Import trusted public keys.

notice "importing trusted public keys"

for KEY in ${TRUSTED_PUBLIC_KEYS[@]}
do

  if [ -f "${ETC_DIR}/public_keys/${KEY}.asc" ]
  then

    /usr/bin/gpg --import "${ETC_DIR}/gpg/${KEY}.asc" \
     &>/dev/null || fail "could not import ${KEY}"

    echo "${KEY}:${DEFAULT_TRUST}:" | /usr/bin/gpg --import-ownertrust \
     &>/dev/null || fail "could not trust ${KEY}"

    "${GPG_BIN_DIR}/gpg.exe" --import "${ETC_DIR}/gpg/${KEY}.asc" \
     &>/dev/null || fail "could not import ${KEY} into gpg4win"

    echo "${KEY}:${DEFAULT_TRUST}:" | "${GPG_BIN_DIR}/gpg.exe" --import-ownertrust \
     &>/dev/null || fail "gpg4win could not trust ${KEY}"

  else
    fail "Public key ${KEY} does not exist"
  fi

done

pass
