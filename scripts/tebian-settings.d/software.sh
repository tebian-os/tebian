# shellcheck shell=bash
# tebian-settings module: software.sh
# Sourced by tebian-settings — do not run directly
#
# Everything installable is one row showing its state, "Name (Installed)" or
# "Name (Not Installed)". Picking one that is missing installs it; picking one
# that is there opens a small menu of what can be done with it. Installs run
# in a terminal, whose exit status never reaches us, so whether one worked is
# read back from the system afterwards, never assumed.

# A pick without its leading glyph (Text Mode has none), so it can be
# matched from its first word: a name in the label can't hit another branch
sw_label() {
    local c="$1"
    printf '%s\n' "${c#"${c%%[A-Za-z0-9]*}"}"
}

# Succeeds when every package named is installed
sw_pkgs_installed() {
    local p
    for p in "$@"; do
        dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "ok installed" || return 1
    done
}

# A program on PATH, looked up afresh: bash remembers where it found a
# command, which would outlive an uninstall done in a terminal
sw_has() {
    hash -r
    command -v "$1" >/dev/null 2>&1
}

# "󰄬 Name (Installed)" or "󰄰 Name (Not Installed)". Args: name, then a
# command that succeeds when it is installed
sw_row() {
    local name="$1"; shift
    if "$@"; then
        printf '%s\n' "󰄬 $name (Installed)"
    else
        printf '%s\n' "󰄰 $name (Not Installed)"
    fi
}

# After an install or a removal in a terminal: says what really happened.
# Args: install|remove, title, name, then the installed-check
sw_report() {
    local what="$1" title="$2" name="$3"; shift 3
    if [ "$what" = install ]; then
        if "$@"; then tnotify "$title" "$name installed"; else tnotify "$title" "$name was not installed"; fi
    else
        if "$@"; then tnotify "$title" "$name was not removed"; else tnotify "$title" "$name removed"; fi
    fi
}

# The small menu of an installed thing. Prints the picked action without
# its glyph; fails on Back or Escape (back to the list). Args: title, action...
sw_actions() {
    local title="$1" c; shift
    c=$(printf '%s\n' "$@" "󰌍 Back" | tfuzzel -d -p " $title | ")
    if [ -z "$c" ] || is_back "$c"; then return 1; fi
    sw_label "$c"
}

software_hub() {
    while true; do
    SH_OPTS="󰖟 Web Browser
󰖟 Web Apps
󰏗 Package Browser
󰚩 AI Tools
󰊴 Software & Gaming
󰆍 Terminal
󰑓 Install Essentials
󰍹 Desktop Environments
󰌍 Back"

    SH_CHOICE=$(echo -e "$SH_OPTS" | tfuzzel -d -p " 󰏗 Software | ")

    [ -n "$SH_CHOICE" ] || menu_close
    if is_back "$SH_CHOICE"; then return; fi

    if [[ "$SH_CHOICE" =~ "Web Browser" ]]; then
        browser_menu
    elif [[ "$SH_CHOICE" =~ "Web Apps" ]]; then
        webapps_menu
    elif [[ "$SH_CHOICE" =~ "Package Browser" ]]; then
        package_browser
    elif [[ "$SH_CHOICE" =~ "AI Tools" ]]; then
        ai_tools_menu
    elif [[ "$SH_CHOICE" =~ "Software & Gaming" ]]; then
        software_menu
    elif [[ "$SH_CHOICE" =~ "Terminal" ]]; then
        terminal_menu
    elif [[ "$SH_CHOICE" =~ "Essentials" ]]; then
        essentials_menu
    elif [[ "$SH_CHOICE" =~ "Desktop Environments" ]]; then
        de_menu
    fi
    done
}

# The install logic lives in tebian-browser, shared with onboarding
browser_menu() {
    while true; do
    local BR_OPTS="" BR_ID BR_CHOICE BR_ACT BR_NAME
    for BR_ID in $(tebian-browser list); do
        if tebian-browser installed "$BR_ID"; then
            BR_OPTS+="󰄬 $(tebian-browser label "$BR_ID") (Installed)\n"
        else
            BR_OPTS+="󰄰 $(tebian-browser label "$BR_ID") (Not Installed)\n"
        fi
    done

    BR_CHOICE=$(echo -e "${BR_OPTS}󰌍 Back" | tfuzzel -d -p " 󰖟 Web Browser | " --width 90)

    [ -n "$BR_CHOICE" ] || menu_close
    if is_back "$BR_CHOICE"; then return; fi

    BR_ID=$(tebian-browser id-of "$BR_CHOICE") || continue
    BR_NAME=$(tebian-browser name "$BR_ID")

    if tebian-browser installed "$BR_ID"; then
        BR_ACT=$(sw_actions "$BR_NAME" "󰖟 Launch $BR_NAME" "󰆴 Remove $BR_NAME") || continue
        case "$BR_ACT" in
            Launch*)
                tebian-browser launch "$BR_ID"
                return
                ;;
            Remove*)
                $TERM_CMD bash -c "tebian-browser remove '$BR_ID'; read -p 'Press Enter to close...'"
                sw_report remove "Web Browser" "$BR_NAME" tebian-browser installed "$BR_ID"
                ;;
        esac
    else
        $TERM_CMD bash -c "tebian-browser install '$BR_ID'; read -p 'Press Enter to close...'"
        sw_report install "Web Browser" "$BR_NAME" tebian-browser installed "$BR_ID"
    fi
    done
}

# Sources and install logic live in tebian-ai-tools. Not on Mod+D or in
# onboarding, unlike a browser: not everyone wants these.
ai_tools_menu() {
    local AI_IDS
    AI_IDS=$(tebian-ai-tools list)
    if [ -z "$AI_IDS" ]; then
        tnotify "AI Tools" "These tools only publish 64-bit builds"
        return
    fi

    while true; do
    local AI_OPTS="" AI_ID AI_CHOICE AI_ACT AI_NAME AI_GROUP AI_LAST=""
    for AI_ID in $AI_IDS; do
        AI_GROUP=$(tebian-ai-tools group "$AI_ID")
        if [ "$AI_GROUP" != "$AI_LAST" ]; then
            if [ "$AI_GROUP" = app ]; then
                AI_OPTS+="── Desktop Apps\n"
            else
                AI_OPTS+="── Terminal Tools\n"
            fi
            AI_LAST=$AI_GROUP
        fi
        if tebian-ai-tools installed "$AI_ID"; then
            AI_OPTS+="󰄬 $(tebian-ai-tools label "$AI_ID") (Installed)\n"
        else
            AI_OPTS+="󰄰 $(tebian-ai-tools label "$AI_ID") (Not Installed)\n"
        fi
    done

    AI_CHOICE=$(echo -e "${AI_OPTS}󰌍 Back" | tfuzzel -d -p " 󰚩 AI Tools | " --width 80)

    [ -n "$AI_CHOICE" ] || menu_close
    if is_back "$AI_CHOICE"; then return; fi

    # The group headers match no tool, so picking one just redraws
    AI_ID=$(tebian-ai-tools id-of "$AI_CHOICE") || continue
    AI_NAME=$(tebian-ai-tools name "$AI_ID")

    if ! tebian-ai-tools installed "$AI_ID"; then
        # In a terminal because it stops to show the source and ask first
        $TERM_CMD bash -c "tebian-ai-tools install '$AI_ID'; read -p 'Press Enter to close...'"
        sw_report install "AI Tools" "$AI_NAME" tebian-ai-tools installed "$AI_ID"
        continue
    fi

    local -a AI_ACTIONS=("󰐊 Open $AI_NAME" "󰚰 Update $AI_NAME")
    if tebian-ai-tools can-remove "$AI_ID"; then
        AI_ACTIONS+=("󰆴 Remove $AI_NAME")
    fi
    AI_ACT=$(sw_actions "$AI_NAME" "${AI_ACTIONS[@]}") || continue

    case "$AI_ACT" in
        Open*)
            if [ "$(tebian-ai-tools group "$AI_ID")" = app ]; then
                tebian-ai-tools run "$AI_ID"
            else
                $TERM_CMD tebian-ai-tools run "$AI_ID" &
            fi
            return
            ;;
        Update*)
            $TERM_CMD bash -c "tebian-ai-tools update '$AI_ID'; read -p 'Press Enter to close...'"
            ;;
        Remove*)
            $TERM_CMD bash -c "tebian-ai-tools remove '$AI_ID'; read -p 'Press Enter to close...'"
            sw_report remove "AI Tools" "$AI_NAME" tebian-ai-tools installed "$AI_ID"
            ;;
    esac
    done
}

de_report_install() {
    if sw_pkgs_installed "$2"; then
        tnotify "Desktop" "$1 installed — select it at login"
    else
        tnotify "Desktop" "$1 was not installed"
    fi
}

de_menu() {
    while true; do
    # Extra desktops picked at the login screen; Sway stays the default.
    # NOTE: COSMIC was removed — it isn't in Debian trixie's repos and the only
    # install paths are fragile third-party/Ubuntu-built repos. Re-add here once
    # Debian ships cosmic-session (trixie-backports or Debian 14), no repo needed.
    local DE_CHOICE DE_NAME DE_PKG DE_ACT CONFIRM

    # The marker package of each desktop, the one the install pulls in
    DE_CHOICE=$( {
        sw_row "GNOME" sw_pkgs_installed gnome-shell
        sw_row "KDE Plasma" sw_pkgs_installed kde-plasma-desktop
        sw_row "Cinnamon" sw_pkgs_installed cinnamon-desktop-environment
        printf '%s\n' "󰌍 Back"
    } | tfuzzel -d -p " 󰍹 Desktops (Sway stays at login) | ")

    [ -n "$DE_CHOICE" ] || menu_close
    if is_back "$DE_CHOICE"; then return; fi

    DE_CHOICE=$(sw_label "$DE_CHOICE")
    case "$DE_CHOICE" in
        GNOME*)      DE_NAME="GNOME";      DE_PKG=gnome-shell ;;
        "KDE Plasma"*) DE_NAME="KDE Plasma"; DE_PKG=kde-plasma-desktop ;;
        Cinnamon*)   DE_NAME="Cinnamon";   DE_PKG=cinnamon-desktop-environment ;;
        *) continue ;;
    esac

    # Installed: its menu, then the confirmation that was always asked
    if sw_pkgs_installed "$DE_PKG"; then
        DE_ACT=$(sw_actions "$DE_NAME (pick it at login)" "󰆴 Remove $DE_NAME") || continue
        [[ "$DE_ACT" == Remove* ]] || continue
        CONFIRM=$(echo -e "Yes, remove $DE_NAME\n󰌍 Cancel" | tfuzzel -d -p " Remove $DE_NAME? | ")
        [[ "$CONFIRM" =~ "Yes" ]] || continue
        DE_CHOICE="Remove $DE_NAME"
    else
        DE_CHOICE="Install $DE_NAME"
    fi

    # GNOME
    if [ "$DE_CHOICE" = "Remove GNOME" ]; then
        $TERM_CMD bash -c "
            echo 'Removing GNOME...'
            sudo apt remove -y gnome-shell gnome-session gnome-control-center gnome-terminal nautilus gdm3 2>/dev/null
            sudo apt autoremove -y 2>/dev/null
            echo ''
            echo 'GNOME removed. Your files are untouched.'
            read -p 'Press Enter to close...'
        "
        sw_report remove "Desktop" "GNOME" sw_pkgs_installed "$DE_PKG"
    elif [ "$DE_CHOICE" = "Install GNOME" ]; then
        $TERM_CMD bash -c "
            echo '========================================='
            echo '  Installing GNOME Desktop'
            echo '========================================='
            echo ''
            echo 'This will download ~1.5GB of packages.'
            echo 'Sway remains your default — pick GNOME at login.'
            echo ''
            sudo apt update
            sudo apt install -y --no-install-recommends \
                gnome-shell gnome-session gnome-control-center \
                gnome-terminal nautilus gnome-text-editor \
                gnome-system-monitor gnome-tweaks \
                adwaita-icon-theme 2>&1
            # Prevent gdm from taking over — keep greetd
            sudo systemctl disable gdm 2>/dev/null || true
            sudo systemctl enable greetd 2>/dev/null || true
            echo ''
            echo 'Done! Select GNOME at the login screen.'
            read -p 'Press Enter to close...'
        "
        de_report_install "GNOME" "$DE_PKG"

    # KDE Plasma
    elif [ "$DE_CHOICE" = "Remove KDE Plasma" ]; then
        $TERM_CMD bash -c "
            echo 'Removing KDE Plasma...'
            sudo apt remove -y kde-plasma-desktop plasma-workspace sddm 2>/dev/null
            sudo apt autoremove -y 2>/dev/null
            echo ''
            echo 'KDE Plasma removed. Your files are untouched.'
            read -p 'Press Enter to close...'
        "
        sw_report remove "Desktop" "KDE Plasma" sw_pkgs_installed "$DE_PKG"
    elif [ "$DE_CHOICE" = "Install KDE Plasma" ]; then
        $TERM_CMD bash -c "
            echo '========================================='
            echo '  Installing KDE Plasma Desktop'
            echo '========================================='
            echo ''
            echo 'This will download ~2GB of packages.'
            echo 'Sway remains your default — pick Plasma at login.'
            echo ''
            sudo apt update
            sudo apt install -y --no-install-recommends \
                kde-plasma-desktop plasma-workspace \
                konsole dolphin kate plasma-nm \
                breeze-icon-theme 2>&1
            # Prevent sddm from taking over — keep greetd
            sudo systemctl disable sddm 2>/dev/null || true
            sudo systemctl enable greetd 2>/dev/null || true
            echo ''
            echo 'Done! Select Plasma at the login screen.'
            read -p 'Press Enter to close...'
        "
        de_report_install "KDE Plasma" "$DE_PKG"

    # Cinnamon
    elif [ "$DE_CHOICE" = "Remove Cinnamon" ]; then
        $TERM_CMD bash -c "
            echo 'Removing Cinnamon...'
            sudo apt remove -y cinnamon-desktop-environment cinnamon lightdm 2>/dev/null
            sudo apt autoremove -y 2>/dev/null
            echo ''
            echo 'Cinnamon removed. Your files are untouched.'
            read -p 'Press Enter to close...'
        "
        sw_report remove "Desktop" "Cinnamon" sw_pkgs_installed "$DE_PKG"
    elif [ "$DE_CHOICE" = "Install Cinnamon" ]; then
        $TERM_CMD bash -c "
            echo '========================================='
            echo '  Installing Cinnamon Desktop'
            echo '========================================='
            echo ''
            echo 'This will download ~1GB of packages.'
            echo 'Sway remains your default — pick Cinnamon at login.'
            echo ''
            sudo apt update
            sudo apt install -y --no-install-recommends \
                cinnamon-desktop-environment 2>&1
            # Prevent lightdm from taking over — keep greetd
            sudo systemctl disable lightdm 2>/dev/null || true
            sudo systemctl enable greetd 2>/dev/null || true
            echo ''
            echo 'Done! Select Cinnamon at the login screen.'
            read -p 'Press Enter to close...'
        "
        de_report_install "Cinnamon" "$DE_PKG"
    fi
    done
}

essentials_menu() {
    # Each row's state is read from the packages its install adds
    local -a E_NAMES=("File Manager [thunar]" "Notifications [mako]" "Clipboard Manager [cliphist]"
        "Screenshot Tools [grim, slurp]" "Screen Lock & Idle [gtklock, swayidle]" "Volume OSD [wob]"
        "Brightness Control [brightnessctl]" "Auto-tiling [autotiling]" "Legacy System Utils [man, locate...]")
    local -a E_PKGS=("thunar" "mako-notifier" "wl-clipboard cliphist" "grim slurp" "gtklock swayidle"
        "wob" "brightnessctl" "autotiling" "man-db plocate lsof strace tree")
    local E_ALL="cliphist xwayland wget pavucontrol gvfs gvfs-backends adwaita-qt thunar papirus-icon-theme btop zram-tools"
    while true; do
    local E_CHOICE E_NAME="" E_LIST="" i

    # Package lists split into words on purpose
    # shellcheck disable=SC2086
    E_CHOICE=$( {
        sw_row "Desktop Essentials - the recommended set" sw_pkgs_installed $E_ALL
        for i in "${!E_NAMES[@]}"; do
            sw_row "${E_NAMES[$i]}" sw_pkgs_installed ${E_PKGS[$i]}
        done
        printf '%s\n' "󰌍 Back"
    } | tfuzzel -d -p " 󰑓 Essentials | " --width 60)

    [ -n "$E_CHOICE" ] || menu_close
    if is_back "$E_CHOICE"; then return; fi

    E_CHOICE=$(sw_label "$E_CHOICE")
    if [[ "$E_CHOICE" == "Desktop Essentials"* ]]; then
        E_NAME="Desktop Essentials"; E_LIST="$E_ALL"
    else
        for i in "${!E_NAMES[@]}"; do
            if [[ "$E_CHOICE" == "${E_NAMES[$i]} ("* ]]; then
                E_NAME="${E_NAMES[$i]%% [*}"; E_LIST="${E_PKGS[$i]}"
                break
            fi
        done
    fi
    [ -n "$E_NAME" ] || continue

    # Already there: installing again is how it gets repaired (it also redoes
    # the setup some of these come with), so that is what its menu offers
    # shellcheck disable=SC2086
    if sw_pkgs_installed $E_LIST; then
        sw_actions "$E_NAME" "󰑓 Reinstall $E_NAME (redoes its setup)" >/dev/null || continue
    fi

    if [ "$E_NAME" = "Legacy System Utils" ]; then
        $TERM_CMD bash -c "
            echo 'Installing Full Debian Standard Utilities...'
            echo 'This restores all tools usually found in a standard Debian install.'
            echo 'Packages: man-db info texinfo plocate nfs-common bind9-host dnsutils'
            echo '          telnet ftp netcat-openbsd traceroute whois lsof strace time'
            echo '          bc dc file tree rsync'
            echo ''
            sudo apt update
            sudo apt install -y \
                man-db info texinfo plocate nfs-common \
                bind9-host dnsutils telnet ftp netcat-openbsd \
                traceroute whois lsof strace time \
                bc dc file tree rsync
            echo ''
            echo 'Done! Standard utilities restored.'
            read -p 'Press Enter to close...'
        "
    elif [ "$E_NAME" = "Desktop Essentials" ]; then
        $TERM_CMD bash -c "
            echo '========================================='
            echo '  Installing Desktop Essentials'
            echo '========================================='
            echo ''
            echo 'Your password is needed to install packages.'
            echo ''
            sudo -v || { echo 'Authentication failed.'; read -p 'Press Enter...'; exit 1; }
            echo ''
            sudo apt update
            sudo apt install -y \
                cliphist \
                xwayland wget \
                pavucontrol \
                gvfs gvfs-backends adwaita-qt \
                thunar papirus-icon-theme \
                btop zram-tools
            echo ''
            echo 'Configuring...'
            mkdir -p ~/.config/mako
            # The shipped config, not a one-liner: it defines the do-not-disturb mode
            [ -f ~/.config/mako/config ] || cp \"\${TEBIAN_DIR:-\$HOME/Tebian}/configs/mako/config\" ~/.config/mako/config 2>/dev/null ||
                echo 'default-timeout=5000' > ~/.config/mako/config
            tebian-lockscreen-setup
            # ZRAM
            if command -v zramctl &>/dev/null; then
                echo -e 'ALGO=zstd\nPERCENT=60' | sudo tee /etc/default/zramswap > /dev/null 2>&1
                sudo systemctl restart zramswap 2>/dev/null || true
            fi
            # Switch greetd to the nwg-hello login screen only when nwg-hello
            # is there to start: otherwise this replaced a working greeter
            # (tuigreet, say) with one that can't run, and nothing to log in
            # with. The shipped config is installed rather than a copy of it
            # here, so it keeps its NVIDIA and keyboard-layout handling.
            greetd_cfg=\"\${TEBIAN_DIR:-\$HOME/Tebian}/configs/greetd/config.toml\"
            if [ -f /etc/greetd/config.toml ] && ! grep -q 'nwg-hello' /etc/greetd/config.toml; then
                if [ -f /etc/nwg-hello/sway-config ] && [ -f \"\$greetd_cfg\" ]; then
                    echo 'Configuring login screen (old config kept as /etc/greetd/config.toml.tebian-bak)...'
                    sudo cp -a /etc/greetd/config.toml /etc/greetd/config.toml.tebian-bak &&
                        sudo install -m 644 \"\$greetd_cfg\" /etc/greetd/config.toml
                else
                    echo 'Login screen left as it is: nwg-hello is not installed.'
                fi
            fi
            echo ''
            echo 'Done! Some features require Sway restart.'
            read -p 'Press Enter to close...'
        "
    elif [ "$E_NAME" = "File Manager" ]; then
        $TERM_CMD bash -c "sudo apt update && sudo apt install -y thunar thunar-archive-plugin file-roller; echo 'Done!'; read -p 'Press Enter...'"
    elif [ "$E_NAME" = "Notifications" ]; then
        $TERM_CMD bash -c "
            sudo apt update && sudo apt install -y mako-notifier
            mkdir -p ~/.config/mako
            # The shipped config, not a one-liner: it defines the do-not-disturb mode
            [ -f ~/.config/mako/config ] || cp \"\${TEBIAN_DIR:-\$HOME/Tebian}/configs/mako/config\" ~/.config/mako/config 2>/dev/null ||
                echo 'default-timeout=5000' > ~/.config/mako/config
            echo 'Done! Run: mako & to start'; read -p 'Press Enter...'
        "
    elif [ "$E_NAME" = "Clipboard Manager" ]; then
        $TERM_CMD bash -c "sudo apt update && sudo apt install -y wl-clipboard cliphist; echo 'Done! Press Super+V for clipboard history'; read -p 'Press Enter...'"
    elif [ "$E_NAME" = "Screenshot Tools" ]; then
        $TERM_CMD bash -c "sudo apt update && sudo apt install -y grim slurp; echo 'Done! Print key takes screenshots'; read -p 'Press Enter...'"
    elif [ "$E_NAME" = "Screen Lock & Idle" ]; then
        $TERM_CMD bash -c "
            sudo apt update && sudo apt install -y gtklock swayidle
            tebian-lockscreen-setup
            echo 'Done! Auto-locks after 5 min idle'; read -p 'Press Enter...'
        "
    elif [ "$E_NAME" = "Volume OSD" ]; then
        $TERM_CMD bash -c "sudo apt update && sudo apt install -y wob; echo 'Done! Volume keys show OSD'; read -p 'Press Enter...'"
    elif [ "$E_NAME" = "Brightness Control" ]; then
        $TERM_CMD bash -c "sudo apt update && sudo apt install -y brightnessctl; echo 'Done! Brightness keys work'; read -p 'Press Enter...'"
    elif [ "$E_NAME" = "Auto-tiling" ]; then
        $TERM_CMD bash -c "sudo apt update && sudo apt install -y autotiling; echo 'Done! Windows auto-tile'; read -p 'Press Enter...'"
    fi
    # shellcheck disable=SC2086
    sw_report install "Essentials" "$E_NAME" sw_pkgs_installed $E_LIST
    done
}

# A config to start from, the first time a terminal is used: never over one
# that exists, which carries the theme and font already chosen
terminal_seed_config() {
    case "$1" in
        kitty)
            local glass="${TEBIAN_DIR:-$HOME/Tebian}/configs/themes/glass/kitty.conf"
            if [ ! -f ~/.config/kitty/kitty.conf ] && [ -f "$glass" ]; then
                mkdir -p ~/.config/kitty
                cp "$glass" ~/.config/kitty/kitty.conf
            fi
            ;;
        foot)
            [ -f ~/.config/foot/foot.ini ] && return 0
            mkdir -p ~/.config/foot
            cat > ~/.config/foot/foot.ini << 'FOOTCONF'
[main]
font=JetBrainsMono Nerd Font:size=11
pad=12x12

[colors]
background=2e3440
foreground=eceff4
selection-background=434c5e
selection-foreground=eceff4
FOOTCONF
            ;;
        alacritty)
            [ -f ~/.config/alacritty/alacritty.toml ] && return 0
            mkdir -p ~/.config/alacritty
            cat > ~/.config/alacritty/alacritty.toml << 'ALACONF'
[font]
normal = { family = "JetBrainsMono Nerd Font", style = "Regular" }
size = 11.0

[colors.primary]
background = "#2e3440"
foreground = "#eceff4"

[window.padding]
x = 12
y = 12
ALACONF
            ;;
    esac
    return 0
}

# The terminals on offer: one row each, the one Super+Return opens marked
# current. Picking another makes it the default, installing it first if needed.
terminal_menu() {
    while true; do
    local DEFAULT_TERM T_CHOICE t desc picked

    # The choice lives in config.user's "terminal" block; the base config's
    # `set $term` is only the fallback
    DEFAULT_TERM=$(tebian_block_get terminal | awk '$1 == "set" && $2 == "$term" { print $3; exit }')
    [ -n "$DEFAULT_TERM" ] || DEFAULT_TERM=$(awk '/^set \$term[[:space:]]/ { print $3; exit }' ~/.config/sway/config 2>/dev/null)

    T_CHOICE=$( {
        for t in kitty foot alacritty gnome-terminal; do
            case "$t" in
                kitty)          desc="GPU accelerated, feature-rich (Tebian's own)" ;;
                foot)           desc="Lightweight, fastest startup" ;;
                alacritty)      desc="GPU, Rust-based, minimal" ;;
                gnome-terminal) desc="Traditional, tabs support" ;;
            esac
            if ! sw_has "$t"; then
                printf '%s\n' "󰄰 $t (Not Installed) - $desc"
            elif [ "$t" = "$DEFAULT_TERM" ]; then
                printf '%s\n' "󰄬 $t - $desc  ● current"
            else
                printf '%s\n' "󰄬 $t - $desc"
            fi
        done
        printf '%s\n' "󰌍 Back"
    } | tfuzzel -d -p " 󰆍 Terminal | " --width 70)

    [ -n "$T_CHOICE" ] || menu_close
    if is_back "$T_CHOICE"; then return; fi

    T_CHOICE=$(sw_label "$T_CHOICE")
    picked="${T_CHOICE%% *}"
    case "$picked" in
        kitty|foot|alacritty|gnome-terminal) ;;
        *) continue ;;
    esac
    [ "$picked" = "$DEFAULT_TERM" ] && sw_has "$picked" && continue

    if ! sw_has "$picked"; then
        $TERM_CMD bash -c '
            echo "Installing $1..."
            sudo apt update && sudo apt install -y "$1" || { echo ""; echo "Install failed."; read -p "Press Enter..."; exit 1; }
            echo ""
            echo "Done! $1 is now your default terminal."
            read -p "Press Enter..."
        ' _ "$picked"
        if ! sw_has "$picked"; then
            tnotify "Terminal" "$picked was not installed — default unchanged"
            continue
        fi
    fi
    terminal_seed_config "$picked"

    # `set $term` alone isn't enough: sway expands variables as it reads
    # each line, so the Super+Return binding in the base config already
    # holds the old value and has to be declared again after it.
    tebian_block_set terminal "set \$term $picked" 'bindsym $mod+Return exec $term'

    # This session's terminal follows the pick: get_term would still answer
    # kitty whenever kitty is installed. Not gnome-terminal, which returns
    # at once instead of waiting for the command it runs, and every
    # "$TERM_CMD bash -c ..." here relies on that wait.
    case "$picked" in
        kitty|foot|alacritty) TERM_CMD="$picked -e" ;;
    esac
    swaymsg reload >/dev/null 2>&1 &
    tnotify "Terminal" "$picked is now the default terminal (Super+Return)"
    done
}

sw_flatpak_install() {
    $TERM_CMD bash -c "echo 'Installing Flatpak & Flathub...'; sudo apt update && sudo apt install -y flatpak && flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo; read -p 'Done! Reboot recommended. Press Enter...'"
}

sw_nix_installed() { sw_pkgs_installed nix-setup-systemd || sw_has nix-env; }
sw_heroic_installed() { [ -e ~/Applications/Heroic.AppImage ]; }
sw_poke_installed() { [ -e ~/Games/PokeMMO/PokeMMO.sh ]; }

software_menu() {
    while true; do
    local HAS_MC ARCH A_CHOICE A_ROW A_NAME="" A_REPORT=""
    local -a A_CHECK=()
    # Older Tebian forced Mojang's .deb past dpkg and held it, which leaves
    # apt refusing every install and upgrade; it gets its own fix-it entry
    if dpkg-query -W minecraft-launcher >/dev/null 2>&1; then
        HAS_MC="DEB"
    elif [ -x ~/Games/minecraft-launcher/minecraft-launcher ]; then
        HAS_MC="YES"
    else
        HAS_MC="NO"
    fi
    # Steam (needs i386) and the Minecraft launcher only exist for x86-64
    ARCH=$(dpkg --print-architecture 2>/dev/null)

    A_ROW=$( {
        sw_row "Flatpak - apps from Flathub" sw_has flatpak
        sw_row "Distrobox - Arch AUR and other distros' apps" sw_has distrobox
        sw_row "Nix Package Manager" sw_nix_installed
        if sw_has steam || [[ "$ARCH" == "amd64" ]]; then
            sw_row "Steam" sw_has steam
        fi
        sw_row "Heroic - Epic and GOG games" sw_heroic_installed
        case "$HAS_MC" in
            DEB) printf '%s\n' "󰄬 Minecraft (Needs Repair: blocks updates)" ;;
            YES) printf '%s\n' "󰄬 Minecraft (Installed)" ;;
            *)   [[ "$ARCH" == "amd64" ]] && printf '%s\n' "󰄰 Minecraft (Not Installed)" ;;
        esac
        sw_row "PokeMMO" sw_poke_installed
        sw_row "Lutris" sw_has lutris
        # Graphics driver channel — newer Mesa via backports helps gaming
        if dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null | grep -q bpo; then
            printf '%s\n' "󰢮 Graphics Drivers (Current: Backports)"
        else
            printf '%s\n' "󰢮 Graphics Drivers (Current: Debian Stable)"
        fi
        printf '%s\n' "󰌍 Back"
    } | tfuzzel -d -p " 󰊴 Software & Gaming | " --width 60)

    [ -n "$A_ROW" ] || menu_close
    if is_back "$A_ROW"; then return; fi

    # The row names the thing; what to do with it is decided here, as the
    # action words the handlers below match on
    A_ROW=$(sw_label "$A_ROW")
    A_CHOICE=""
    case "$A_ROW" in
        Flatpak*)
            A_NAME="Flatpak"; A_CHECK=(sw_has flatpak)
            if "${A_CHECK[@]}"; then
                sw_actions "Flatpak" "󰏗 Reinstall Flatpak (re-adds Flathub)" >/dev/null || continue
            fi
            A_CHOICE="Install Flatpak" ;;
        Distrobox*)
            A_NAME="Distrobox"; A_CHECK=(sw_has distrobox)
            if "${A_CHECK[@]}"; then
                sw_actions "Distrobox" "󰏗 Reinstall Distrobox (shows the AUR steps)" >/dev/null || continue
            fi
            A_CHOICE="Install Distrobox" ;;
        Nix*)
            A_NAME="Nix"; A_CHECK=(sw_nix_installed)
            if "${A_CHECK[@]}"; then
                sw_actions "Nix" "󰏗 Reinstall Nix" >/dev/null || continue
            fi
            A_CHOICE="Install Nix" ;;
        Steam*)
            A_NAME="Steam"; A_CHECK=(sw_has steam)
            if "${A_CHECK[@]}"; then
                A_CHOICE=$(sw_actions "Steam" "󰓓 Launch Steam" "󰆴 Uninstall Steam") || continue
            else
                A_CHOICE="Install Steam"
            fi ;;
        Heroic*)
            A_NAME="Heroic"; A_CHECK=(sw_heroic_installed)
            if "${A_CHECK[@]}"; then
                A_CHOICE=$(sw_actions "Heroic" "󰍳 Launch Heroic" "󰆴 Uninstall Heroic") || continue
            else
                A_CHOICE="Install Heroic"
            fi ;;
        Minecraft*)
            A_NAME="Minecraft"; A_CHECK=(test -x "$HOME/Games/minecraft-launcher/minecraft-launcher")
            case "$HAS_MC" in
                DEB) A_CHOICE=$(sw_actions "Minecraft" "󰺵 Reinstall Minecraft (fixes blocked updates)" "󰆴 Uninstall Minecraft") || continue ;;
                YES) A_CHOICE=$(sw_actions "Minecraft" "󰺵 Launch Minecraft" "󰆴 Uninstall Minecraft") || continue ;;
                *)   A_CHOICE="Install Minecraft" ;;
            esac ;;
        PokeMMO*)
            A_NAME="PokeMMO"; A_CHECK=(sw_poke_installed)
            if "${A_CHECK[@]}"; then
                A_CHOICE=$(sw_actions "PokeMMO" "󰄛 Launch PokeMMO" "󰆴 Uninstall PokeMMO") || continue
            else
                A_CHOICE="Install PokeMMO"
            fi ;;
        Lutris*)
            A_NAME="Lutris"; A_CHECK=(sw_has lutris)
            if "${A_CHECK[@]}"; then
                A_CHOICE=$(sw_actions "Lutris" "󰊴 Launch Lutris") || continue
            else
                A_CHOICE="Install Lutris"
            fi ;;
        "Graphics Drivers"*)
            A_CHOICE="Graphics Drivers" ;;
        *) continue ;;
    esac
    # Installs and removals that run in a terminal are checked afterwards;
    # the ones done here report themselves
    case "$A_CHOICE" in
        Install*|Reinstall*) A_REPORT=install ;;
        "Uninstall Steam") A_REPORT=remove ;;
        # Only the old .deb is removed in a terminal
        "Uninstall Minecraft")
            if [ "$HAS_MC" = DEB ]; then
                A_REPORT=remove; A_CHECK=(sw_pkgs_installed minecraft-launcher)
            fi ;;
    esac

    # Action Handlers
    if [[ "$A_CHOICE" =~ "Install Flatpak" ]]; then
        sw_flatpak_install
    elif [[ "$A_CHOICE" =~ "Install Distrobox" ]]; then
        $TERM_CMD bash -c "echo 'Installing Distrobox & Podman...'; sudo apt update && sudo apt install -y distrobox podman; echo '--------------------------------'; echo 'To use AUR:'; echo '1. distrobox create --name arch --image archlinux'; echo '2. distrobox enter arch'; echo '3. sudo pacman -S --needed git base-devel'; echo '4. git clone https://aur.archlinux.org/yay.git && cd yay && makepkg -si'; read -p 'Done! Press Enter...'"
    elif [[ "$A_CHOICE" =~ "Install Nix" ]]; then
        # Debian's own Nix packages: signed by the Debian archive like
        # everything else apt installs, instead of piping a script from
        # nixos.org into a root shell
        $TERM_CMD bash -c '
            echo "Installing Nix Package Manager (Debian package)..."
            echo ""
            if ! sudo apt update || ! sudo apt install -y nix-setup-systemd; then
                echo ""
                echo "❌ Install failed."
                read -p "Press Enter..."; exit 1
            fi
            # The daemon only serves members of nix-users
            sudo usermod -aG nix-users "$USER"
            echo ""
            echo "✅ Done. Log out and back in (for the nix-users group), then:"
            echo "   nix-channel --add https://nixos.org/channels/nixpkgs-unstable"
            echo "   nix-channel --update"
            read -p "Press Enter..."
        '

    elif [[ "$A_CHOICE" =~ "Install Steam" ]]; then
        $TERM_CMD bash -c "
            echo 'Installing Steam...'
            echo ''
            # Steam requires contrib + non-free repos and i386 architecture
            sudo dpkg --add-architecture i386
            # Enable contrib and non-free on Debian sources (either format)
            source \"\$TEBIAN_COMMON\"
            tebian_apt_add_components 'contrib non-free'
            sudo apt update
            sudo apt install -y xwayland 2>/dev/null || true
            if ! sudo apt install -y steam-installer; then
                echo ''
                echo 'steam-installer failed. Trying steam-launcher...'
                sudo apt install -y steam-launcher 2>/dev/null || echo 'Steam install failed. You may need to install from store.steampowered.com'
            fi
            echo ''
            echo 'Done!'
            read -p 'Press Enter...'
        "
    elif [[ "$A_CHOICE" =~ "Launch Steam" ]]; then
        $TERM_CMD bash -c "steam 2>&1; echo ''; echo 'Steam exited.'; read -p 'Press Enter...'" &
    elif [[ "$A_CHOICE" =~ "Uninstall Steam" ]]; then
        $TERM_CMD bash -c "sudo apt purge -y steam-installer steam; sudo apt autoremove -y; read -p 'Steam removed. Enter...'"
    
    elif [[ "$A_CHOICE" =~ "Install Heroic" ]]; then
        $TERM_CMD bash -c '
            fail() { echo ""; echo "❌ $1"; read -p "Press Enter..."; exit 1; }
            # Pinned release + SHA-256 (GitHub asset digests, re-checked by
            # download). Bump version and both sums together.
            HEROIC_VER=2.22.4
            case "$(dpkg --print-architecture)" in
                amd64) asset=x86_64; sum=1664fc3c8e746325f049273272a0eae5a7f653bd3eb4534c2e2a26ef90086e99 ;;
                arm64) asset=arm64;  sum=a637b2a1351607a6d0b955954a832d964ba261c9460398ac7bb3589e047fb58e ;;
                *) fail "Heroic publishes no build for this CPU." ;;
            esac
            # AppImages mount themselves with FUSE 2, which Debian no longer
            # installs by default; without it Heroic silently never starts
            echo "Installing FUSE 2 (AppImages need it)..."
            sudo apt update
            sudo apt install -y libfuse2t64 || sudo apt install -y libfuse2 || fail "Could not install FUSE 2."
            echo ""
            echo "Downloading Heroic $HEROIC_VER ($asset)..."
            mkdir -p ~/Applications
            tmp=$(mktemp ~/Applications/.Heroic.XXXXXX) || fail "Could not create a temporary file."
            if ! curl --proto "=https" -fL -o "$tmp" "https://github.com/Heroic-Games-Launcher/HeroicGamesLauncher/releases/download/v${HEROIC_VER}/Heroic-${HEROIC_VER}-linux-${asset}.AppImage"; then
                rm -f "$tmp"
                fail "Download failed — check your connection or the release page."
            fi
            if ! echo "$sum  $tmp" | sha256sum -c --quiet - >/dev/null 2>&1; then
                rm -f "$tmp"
                fail "The Heroic download does not match its pinned SHA-256 — not installed."
            fi
            chmod +x "$tmp" && mv "$tmp" ~/Applications/Heroic.AppImage
            mkdir -p ~/.local/share/applications
            cat > ~/.local/share/applications/heroic.desktop << DESKEOF
[Desktop Entry]
Name=Heroic Games Launcher
Comment=Epic Games & GOG client
Exec=$HOME/Applications/Heroic.AppImage
Icon=heroic
Type=Application
Categories=Game;
DESKEOF
            echo ""
            echo "Done!"
            read -p "Press Enter..."
        '
    elif [[ "$A_CHOICE" =~ "Launch Heroic" ]]; then
        # Installs from before Heroic's menu entry pulled in FUSE 2 lack it
        if ! compgen -G "/usr/lib/*/libfuse.so.2" >/dev/null && ! compgen -G "/lib/*/libfuse.so.2" >/dev/null; then
            tebian_term_apt_install libfuse2t64 || { tnotify "Software" "Heroic needs FUSE 2 (libfuse2t64) to start"; continue; }
        fi
        setsid ~/Applications/Heroic.AppImage >/dev/null 2>&1 &
    elif [[ "$A_CHOICE" =~ "Uninstall Heroic" ]]; then
        rm -f ~/Applications/Heroic.AppImage ~/.local/share/applications/heroic.desktop && tnotify "Software" "Heroic removed"

    elif [[ "$A_CHOICE" =~ "Install Minecraft" || "$A_CHOICE" =~ "Reinstall Minecraft" ]]; then
        # Mojang's tarball, unpacked in the home folder. Their .deb depends
        # on library names from before Debian's 64-bit time transition
        # (libgdk-pixbuf2.0-0), which trixie doesn't have, so it can't be
        # installed by apt; forcing it past dpkg instead left an unmet
        # dependency that blocked every apt install and upgrade, security
        # updates included. The launcher fetches its own Java.
        $TERM_CMD bash -c '
            fail() { echo ""; echo "❌ $1"; read -p "Press Enter..."; exit 1; }
            echo "Installing Minecraft..."
            echo ""
            sudo -v || fail "Authentication failed."
            if dpkg-query -W minecraft-launcher >/dev/null 2>&1; then
                echo "Removing the old Minecraft package that was blocking apt..."
                sudo apt-mark unhold minecraft-launcher >/dev/null 2>&1
                sudo dpkg --purge minecraft-launcher || fail "Could not remove the old minecraft-launcher package."
                echo ""
            fi
            # Same libraries the .deb asks for, by the names this release uses
            pick() { if apt-cache show "$1" >/dev/null 2>&1; then echo "$1"; else echo "$2"; fi; }
            sudo apt update
            echo ""
            echo "Installing the libraries the launcher needs..."
            sudo apt install -y "$(pick libgtk-3-0t64 libgtk-3-0)" "$(pick libgdk-pixbuf-2.0-0 libgdk-pixbuf2.0-0)" \
                "$(pick libasound2t64 libasound2)" "$(pick libcups2t64 libcups2)" \
                libnss3 libgbm1 libxss1 libxtst6 xdg-utils xwayland || fail "Could not install the libraries."
            echo ""
            echo "Downloading the launcher from Mojang..."
            tmp=$(mktemp -d) || fail "Could not create a temporary folder."
            trap "rm -rf \"$tmp\"" EXIT
            curl --proto "=https" -fSL -o "$tmp/mc.tar.gz" https://launcher.mojang.com/download/Minecraft.tar.gz ||
                fail "Download failed."
            # Mojang serves this at an unversioned URL. Pinned to the build
            # Tebian checked (Oct 2024); if Mojang replaces it, this refuses
            # rather than run an unchecked binary, until Tebian pins the new one.
            echo "695269281547bbbcf47fe74633027a0e4ddc13a61060c686a7217e85d314e45e  $tmp/mc.tar.gz" |
                sha256sum -c --quiet - >/dev/null 2>&1 ||
                fail "Mojang'"'"'s launcher download has changed since Tebian last checked it (SHA-256 mismatch), so it was not installed. Update Tebian (tebian-update), or install it yourself from minecraft.net."
            tar -xzf "$tmp/mc.tar.gz" -C "$tmp" && [ -x "$tmp/minecraft-launcher/minecraft-launcher" ] ||
                fail "The download is not the launcher Mojang usually ships."
            mkdir -p ~/Games
            rm -rf ~/Games/minecraft-launcher
            mv "$tmp/minecraft-launcher" ~/Games/ || fail "Could not install to ~/Games."
            mkdir -p ~/.local/share/applications
            cat > ~/.local/share/applications/minecraft-launcher.desktop << DESKEOF
[Desktop Entry]
Name=Minecraft Launcher
Comment=Official Minecraft launcher
Exec=$HOME/Games/minecraft-launcher/minecraft-launcher
Icon=applications-games
Type=Application
Categories=Game;
DESKEOF
            echo ""
            echo "Done! Launch Minecraft from the menu."
            read -p "Press Enter..."
        '
    elif [[ "$A_CHOICE" =~ "Launch Minecraft" ]]; then
        setsid ~/Games/minecraft-launcher/minecraft-launcher >/dev/null 2>&1 &
    elif [[ "$A_CHOICE" =~ "Uninstall Minecraft" ]]; then
        # Worlds and settings live in ~/.minecraft and are kept
        if [[ "$HAS_MC" == "DEB" ]]; then
            $TERM_CMD bash -c "sudo apt-mark unhold minecraft-launcher >/dev/null 2>&1; sudo dpkg --purge minecraft-launcher; rm -f ~/.local/share/applications/minecraft-launcher.desktop; read -p 'Minecraft removed (worlds in ~/.minecraft are kept). Enter...'"
        else
            rm -rf ~/Games/minecraft-launcher ~/.local/share/applications/minecraft-launcher.desktop &&
                tnotify "Software" "Minecraft removed (worlds in ~/.minecraft are kept)"
        fi

    elif [[ "$A_CHOICE" =~ "Install PokeMMO" ]]; then
        $TERM_CMD bash -c "
            echo 'Installing PokeMMO...'
            echo ''
            echo 'Installing dependencies...'
            sudo apt update
            sudo apt install -y default-jre unzip xwayland 2>/dev/null || true
            echo 'Downloading PokeMMO client...'
            mkdir -p ~/Games/PokeMMO
            # Private temp file: a fixed /tmp name can be planted by another user
            zip=\$(mktemp --suffix=.zip) || exit 1
            curl --proto '=https' -fSL -o \"\$zip\" https://dl.pokemmo.com/PokeMMO-Client.zip || { rm -f \"\$zip\"; echo 'Download failed.'; read -p 'Press Enter...'; exit 1; }
            # Unversioned URL, pinned to the client Tebian checked (Nov 2026).
            # PokeMMO updates itself once installed; a newer zip is refused
            # until Tebian pins it, rather than run unchecked.
            if ! echo \"c4f776c87e979e5d88875a16ece22685787edada3cd34048fcb96ac77a2e0690  \$zip\" | sha256sum -c --quiet - >/dev/null 2>&1; then
                rm -f \"\$zip\"
                echo 'PokeMMO-Client.zip has changed since Tebian last checked it (SHA-256 mismatch), so it was not installed.'
                echo 'Update Tebian (tebian-update), or install it yourself from pokemmo.com.'
                read -p 'Press Enter...'; exit 1
            fi
            echo 'Extracting...'
            unzip -o \"\$zip\" -d ~/Games/PokeMMO
            rm -f \"\$zip\"
            chmod +x ~/Games/PokeMMO/PokeMMO.sh 2>/dev/null
            mkdir -p ~/.local/share/applications
            cat > ~/.local/share/applications/pokemmo.desktop << DESKEOF
[Desktop Entry]
Name=PokeMMO
Comment=Free Pokemon MMO
Exec=bash -c \"cd \\\$HOME/Games/PokeMMO && ./PokeMMO.sh\"
Icon=applications-games
Type=Application
Categories=Game;
DESKEOF
            echo ''
            echo 'Done! PokeMMO installed to ~/Games/PokeMMO'
            read -p 'Press Enter...'
        "
    elif [[ "$A_CHOICE" =~ "Launch PokeMMO" ]]; then
        bash -c "cd ~/Games/PokeMMO && ./PokeMMO.sh" &
    elif [[ "$A_CHOICE" =~ "Uninstall PokeMMO" ]]; then
        rm -rf ~/Games/PokeMMO ~/.local/share/applications/pokemmo.desktop && tnotify "Software" "PokeMMO removed"
    
    elif [[ "$A_CHOICE" =~ "Install Lutris" ]]; then
        $TERM_CMD bash -c "echo 'Installing Lutris...'; sudo apt update && sudo apt install -y lutris; echo 'Done!'; read -p 'Press Enter to close...'"
    elif [[ "$A_CHOICE" =~ "Launch Lutris" ]]; then
        setsid lutris >/dev/null 2>&1 &
    elif [[ "$A_CHOICE" =~ "Graphics Drivers" ]]; then
        gfx_drivers_menu
    fi
    if [ -n "$A_REPORT" ]; then
        sw_report "$A_REPORT" "Software" "$A_NAME" "${A_CHECK[@]}"
    fi
    done
}

# ── Graphics drivers (Mesa channel) ──
# Debian stable freezes Mesa for ~2 years; trixie-backports tracks a recent
# series with months of GPU fixes (Intel ANV especially — game artifacts).
# backports is NotAutomatic, so enabling the repo upgrades nothing by itself;
# only the Mesa set is pulled from it, explicitly, with -t.
gfx_drivers_menu() {
    while true; do
        local mesa_ver channel m_bpo="" m_stable="" G_CHOICE G_WANT
        mesa_ver=$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null)
        if echo "$mesa_ver" | grep -q bpo; then
            channel="Backports"; m_bpo="  ● current"
        else
            channel="Debian Stable"; m_stable="  ● current"
        fi

        local mesa_show="Mesa ${mesa_ver%%-*}"
        [ -n "$mesa_ver" ] || mesa_show="Mesa not installed"

        # Picking the current one runs it again: that is how the 32-bit half
        # Steam needs gets pulled in after Steam is installed
        G_CHOICE=$(printf '%s\n' "󰢮 Backports: newer Mesa, fixes game glitches$m_bpo" \
            "󰒙 Debian Stable: the frozen version$m_stable" "󰌍 Back" \
            | tfuzzel -d -p " 󰢮 Graphics Drivers ($mesa_show) | " --width 60)
        [ -n "$G_CHOICE" ] || menu_close
        if is_back "$G_CHOICE"; then return; fi
        G_CHOICE=$(sw_label "$G_CHOICE")

        if [[ "$G_CHOICE" == Backports* ]]; then
            G_WANT="Backports"
            $TERM_CMD bash -c "
                echo 'Enabling trixie-backports (NotAutomatic: nothing else will upgrade)...'
                # A second entry for a suite already in the sources makes
                # apt warn 'configured multiple times' on every update
                if ! grep -rqs 'trixie-backports' /etc/apt/sources.list /etc/apt/sources.list.d/; then
                    echo 'deb http://deb.debian.org/debian trixie-backports main contrib non-free non-free-firmware' | sudo tee /etc/apt/sources.list.d/tebian-backports.list >/dev/null
                fi
                sudo apt update
                PKGS='mesa-vulkan-drivers libgl1-mesa-dri'
                # Steam needs the 32-bit half too — match whatever is installed
                if dpkg -l mesa-vulkan-drivers:i386 2>/dev/null | grep -q '^ii'; then
                    PKGS=\"\$PKGS mesa-vulkan-drivers:i386 libgl1-mesa-dri:i386\"
                fi
                echo ''
                echo \"Installing from backports: \$PKGS\"
                sudo apt install -y -t trixie-backports \$PKGS
                echo ''
                echo 'Done — reboot (or log out/in) so everything picks up the new driver.'
                read -p 'Press Enter...'
            "
        elif [[ "$G_CHOICE" == "Debian Stable"* ]]; then
            G_WANT="Debian Stable"
            $TERM_CMD bash -c "
                # Downgrade the Mesa family back to stable, then drop the repo
                # file this toggle created.
                PKGS=\$(dpkg-query -W -f='\${Package}:\${Architecture} \${Version}\n' 2>/dev/null | grep bpo | grep -E 'mesa|libgl|libegl|libgbm|gallium|vulkan|libdrm|llvm|spirv' | cut -d' ' -f1 | sed 's|\$|/trixie|')
                if [ -z \"\$PKGS\" ]; then
                    echo 'Nothing from backports installed — already on stable.'
                else
                    echo \"Downgrading: \$PKGS\"
                    sudo apt install -y --allow-downgrades \$PKGS
                fi
                # Keep the repo while anything else still comes from it (e.g.
                # Quickshell for the Modern bar's panels) — dropping it would
                # silently stop those packages getting updates
                if dpkg-query -W -f='\${Version}\n' 2>/dev/null | grep -q bpo; then
                    echo 'Other backports packages are installed — keeping trixie-backports enabled.'
                else
                    sudo rm -f /etc/apt/sources.list.d/tebian-backports.list
                fi
                sudo apt update
                echo ''
                echo 'Back on Debian stable Mesa — reboot (or log out/in) to apply.'
                read -p 'Press Enter...'
            "
        else
            continue
        fi
        mesa_ver=$(dpkg-query -W -f='${Version}' mesa-vulkan-drivers 2>/dev/null)
        if echo "$mesa_ver" | grep -q bpo; then channel="Backports"; else channel="Debian Stable"; fi
        if [ "$channel" = "$G_WANT" ]; then
            tnotify "Graphics Drivers" "$channel (Mesa ${mesa_ver%%-*}) — reboot to use it"
        else
            tnotify "Graphics Drivers" "Not changed: still $channel"
        fi
    done
}

package_browser() {
    while true; do
    local PB_CHOICE FP_NOTE=""
    sw_has flatpak || FP_NOTE=" (Flatpak Not Installed)"

    PB_CHOICE=$(printf '%s\n' "󰍉 Search APT Packages" "󰍉 Search Flatpak Apps$FP_NOTE" \
        "󰏗 Browse Installed (APT)" "󰏗 Browse Installed (Flatpak)$FP_NOTE" "󰌍 Back" \
        | tfuzzel -d -p " 󰏗 Packages | ")

    [ -n "$PB_CHOICE" ] || menu_close
    if is_back "$PB_CHOICE"; then return; fi

    case "$(sw_label "$PB_CHOICE")" in
        "Search APT"*)                 apt_search ;;
        "Search Flatpak"*)             flatpak_search ;;
        "Browse Installed (APT)"*)     apt_installed_browser ;;
        "Browse Installed (Flatpak)"*) flatpak_installed_browser ;;
    esac
    done
}

# Searching for one package: the results stay up after acting on one, with
# its new state, until Back. Escape at a step goes back to the menu before it.
apt_search() {
    local QUERY
    QUERY=$(echo "" | tfuzzel -d -p " 󰍉 APT Search: ")
    if [[ -z "$QUERY" ]]; then return; fi

    local RESULTS
    RESULTS=$(apt-cache search "$QUERY" 2>/dev/null | pkg_rank_by_name "$QUERY" ' - ')
    local COUNT
    COUNT=$(echo "$RESULTS" | grep -c . 2>/dev/null; true)

    if [[ "$COUNT" -eq 0 ]]; then
        tnotify "Package Browser" "No results for: $QUERY"
        return
    fi

    if [[ "$COUNT" -gt 50 ]]; then
        tnotify "Package Browser" "$COUNT results — showing the best 50. Try a more specific search."
    fi

    # Ranked above, so the package actually searched for is never cut off
    local TOP_RESULTS
    TOP_RESULTS=$(echo "$RESULTS" | head -50)
    local PKG_NAMES
    PKG_NAMES=$(echo "$TOP_RESULTS" | awk -F' - ' '{print $1}')

    while true; do
    # Batch check install state, again each time: the last pick may have
    # changed it
    local INSTALLED_PKGS
    INSTALLED_PKGS=$(echo "$PKG_NAMES" | xargs dpkg -l 2>/dev/null | awk '/^ii/{print $2}')

    # The state is in words after the name too: Text Mode drops the glyph
    local MENU="󰌍 Back"
    while IFS= read -r LINE; do
        local PKG_NAME
        PKG_NAME=$(echo "$LINE" | awk -F' - ' '{print $1}')
        local DESC="${LINE#* - }"
        if echo "$INSTALLED_PKGS" | grep -qx "$PKG_NAME"; then
            MENU+=$'\n'"󰄬 $PKG_NAME (Installed) - $DESC"
        else
            MENU+=$'\n'"󰄰 $PKG_NAME - $DESC"
        fi
    done <<< "$TOP_RESULTS"

    local SEL
    SEL=$(printf '%s\n' "$MENU" | tfuzzel -d -p " 󰏗 Results ($COUNT) | ")

    if [ -z "$SEL" ] || is_back "$SEL"; then return; fi

    # Extract package name — strip only the known status icons (in no_icons
    # mode the icon is already gone, so a blanket "delete first word" would
    # eat the package name itself), then take the first field
    local SEL_PKG
    SEL_PKG=$(echo "$SEL" | sed -E 's/^[[:space:]]*[󰄬󰄰✓✗] *//; s/^[[:space:]]+//' | awk '{print $1}')
    apt_package_action "$SEL_PKG"
    done
}

apt_package_action() {
    local PKG="$1"
    local IS_INSTALLED=false
    dpkg -l "$PKG" 2>/dev/null | grep -q "^ii" && IS_INSTALLED=true

    local DESC
    # Debian splits descriptions out: the field is Description-en there
    DESC=$(apt-cache show "$PKG" 2>/dev/null | awk -F': ' '/^Description(-[a-z][a-z](_[A-Z][A-Z])?)?:/{print $2; exit}')
    local SIZE
    SIZE=$(apt-cache show "$PKG" 2>/dev/null | awk -F': ' '/^Installed-Size:/{print $2; exit}')

    local ACTION_OPTS
    if $IS_INSTALLED; then
        ACTION_OPTS="󰆴 Uninstall $PKG"
    else
        ACTION_OPTS="󰏗 Install $PKG"
    fi
    [ -n "$DESC" ] && ACTION_OPTS+="\n󰋽 $DESC"
    [ -n "$SIZE" ] && ACTION_OPTS+="\n󰋊 Size: ${SIZE} KB"
    ACTION_OPTS+="\n󰌍 Back"

    local A_CHOICE
    while true; do
        A_CHOICE=$(echo -e "$ACTION_OPTS" | tfuzzel -d -p " 󰏗 $PKG | ")
        if [ -z "$A_CHOICE" ] || is_back "$A_CHOICE"; then return; fi
        # Whole-label matches: the description row can contain "Install" too.
        # That row and the size are only there to read: picking them keeps
        # the menu up.
        if [[ "$A_CHOICE" == *"Uninstall $PKG" || "$A_CHOICE" == *"Install $PKG" ]]; then
            break
        fi
    done

    if [[ "$A_CHOICE" == *"Uninstall $PKG" ]]; then
        $TERM_CMD bash -c "
            echo 'Removing $PKG...'
            sudo apt remove -y '$PKG'
            echo ''
            echo 'Done!'
            read -p 'Press Enter to close...'
        "
        sw_report remove "Package Browser" "$PKG" sw_pkgs_installed "$PKG"
    else
        $TERM_CMD bash -c "
            echo 'Installing $PKG...'
            sudo apt update && sudo apt install -y '$PKG'
            echo ''
            echo 'Done!'
            read -p 'Press Enter to close...'
        "
        sw_report install "Package Browser" "$PKG" sw_pkgs_installed "$PKG"
    fi
}

# Sort search results so the package you typed comes first: exact name,
# then names starting with the query, then names containing it, then
# matches only in the description; shorter names first among name matches
# (git, git-all, git-lfs before git-buildpackage-...). apt-cache's own
# order is by package index, and only 50 are shown: searching "firefox"
# or "git" left the package itself off the list entirely.
# Reads "name<SEP>rest" lines. Args: query sep
pkg_rank_by_name() {
    Q="$1" SEP="$2" awk '
        BEGIN { q = tolower(ENVIRON["Q"]); sep = ENVIRON["SEP"] }
        {
            i = index($0, sep)
            name = tolower(i ? substr($0, 1, i - 1) : $0)
            if (name == q) r = 0
            else if (index(name, q) == 1) r = 1
            else if (index(name, q)) r = 2
            else r = 3
            # Description-only matches keep the order apt-cache gave
            print r "\t" (r < 3 ? length(name) : 0) "\t" NR "\t" $0
        }' | sort -t $'\t' -k1,1n -k2,2n -k3,3n | cut -f4-
}

apt_installed_browser() {
    while true; do
        local INSTALLED
        INSTALLED=$(apt-mark showmanual 2>/dev/null | sort)
        local COUNT
        COUNT=$(echo "$INSTALLED" | grep -c . 2>/dev/null; true)

        if [[ "$COUNT" -eq 0 ]]; then
            tnotify "Package Browser" "No manually installed packages found."
            return
        fi

        local MENU="󰌍 Back"
        while IFS= read -r PKG; do
            [ -z "$PKG" ] && continue
            MENU+="\n  $PKG"
        done <<< "$INSTALLED"

        local SEL
        SEL=$(echo -e "$MENU" | tfuzzel -d -p " 󰏗 Installed APT ($COUNT) | ")

        [ -n "$SEL" ] || menu_close
        if is_back "$SEL"; then return; fi

        local SEL_PKG
        SEL_PKG=$(echo "$SEL" | awk '{print $1}')
        apt_package_action "$SEL_PKG"
    done
}

# Flatpak missing: offer it here instead of a dead end. Succeeds once it
# is there.
flatpak_need() {
    sw_has flatpak && return 0
    local c
    c=$(printf '%s\n' "󰏗 Install Flatpak (apps from Flathub)" "󰌍 Back" \
        | tfuzzel -d -p " 󰏗 Flatpak not installed | ")
    if [ -z "$c" ] || is_back "$c"; then return 1; fi
    sw_flatpak_install
    sw_report install "Package Browser" "Flatpak" sw_has flatpak
    sw_has flatpak
}

flatpak_app_installed() {
    flatpak list --app --columns=application 2>/dev/null | grep -qxF -- "$1"
}

flatpak_search() {
    flatpak_need || return

    local QUERY
    QUERY=$(echo "" | tfuzzel -d -p " 󰍉 Flatpak Search: ")
    if [[ -z "$QUERY" ]]; then return; fi

    # Name first so it can be ranked like the APT results. Remotes so the
    # install comes from the remote that has the app, not always flathub;
    # before the description, which can be empty (read would then shift)
    local RESULTS
    RESULTS=$(flatpak search "$QUERY" --columns=name,application,remotes,description 2>/dev/null |
        pkg_rank_by_name "$QUERY" $'\t')
    local COUNT
    COUNT=$(echo "$RESULTS" | grep -c . 2>/dev/null; true)

    if [[ "$COUNT" -eq 0 ]]; then
        tnotify "Package Browser" "No Flatpak results for: $QUERY"
        return
    fi

    while true; do
    # Read again each time round: the last pick may have changed it
    local INSTALLED_APPS
    INSTALLED_APPS=$(flatpak list --app --columns=application 2>/dev/null)

    local MENU="󰌍 Back"
    local -A APP_REMOTE=()
    while IFS=$'\t' read -r APP_NAME APP_ID APP_REMOTES APP_DESC; do
        [ -z "$APP_ID" ] && continue
        APP_REMOTE[$APP_ID]="${APP_REMOTES%%,*}"
        local LABEL="$APP_NAME"
        if echo "$INSTALLED_APPS" | grep -qx "$APP_ID"; then
            LABEL+=" (Installed)"
            [ -n "$APP_DESC" ] && LABEL+=" - $APP_DESC"
            MENU+=$'\n'"󰄬 $LABEL [$APP_ID]"
        else
            [ -n "$APP_DESC" ] && LABEL+=" - $APP_DESC"
            MENU+=$'\n'"󰄰 $LABEL [$APP_ID]"
        fi
    done <<< "$RESULTS"

    local SEL
    SEL=$(printf '%s\n' "$MENU" | tfuzzel -d -p " 󰏗 Flatpak ($COUNT) | ")

    if [ -z "$SEL" ] || is_back "$SEL"; then return; fi

    # Extract app ID from brackets
    local APP_ID
    APP_ID=$(echo "$SEL" | sed -n 's/.*\[\([^]]*\)\].*/\1/p')
    [ -z "$APP_ID" ] && continue

    local FP_CHOICE
    if flatpak_app_installed "$APP_ID"; then
        FP_CHOICE=$(sw_actions "$APP_ID" "󰆴 Uninstall $APP_ID") || continue
    else
        FP_CHOICE=$(sw_actions "$APP_ID" "󰏗 Install $APP_ID") || continue
    fi

    # Whole-label matches: "Uninstall org.x.Installer" contains "Install"
    if [[ "$FP_CHOICE" == "Uninstall $APP_ID" ]]; then
        APP_ID="$APP_ID" $TERM_CMD bash -c '
            echo "Removing $APP_ID..."
            flatpak uninstall -y "$APP_ID"
            echo ""
            echo "Done!"
            read -p "Press Enter to close..."
        '
        sw_report remove "Package Browser" "$APP_ID" flatpak_app_installed "$APP_ID"
    elif [[ "$FP_CHOICE" == "Install $APP_ID" ]]; then
        local FP_REMOTE="${APP_REMOTE[$APP_ID]:-flathub}"
        APP_ID="$APP_ID" FP_REMOTE="$FP_REMOTE" $TERM_CMD bash -c '
            echo "Installing $APP_ID from $FP_REMOTE..."
            flatpak install -y "$FP_REMOTE" "$APP_ID"
            echo ""
            echo "Done!"
            read -p "Press Enter to close..."
        '
        sw_report install "Package Browser" "$APP_ID" flatpak_app_installed "$APP_ID"
    fi
    done
}

flatpak_installed_browser() {
    flatpak_need || return

    while true; do
        local INSTALLED
        INSTALLED=$(flatpak list --app --columns=application,name 2>/dev/null)
        local COUNT
        COUNT=$(echo "$INSTALLED" | grep -c . 2>/dev/null; true)

        if [[ "$COUNT" -eq 0 ]]; then
            tnotify "Package Browser" "No Flatpak apps installed."
            return
        fi

        local MENU="󰌍 Back"
        while IFS=$'\t' read -r APP_ID APP_NAME; do
            [ -z "$APP_ID" ] && continue
            MENU+="\n  $APP_NAME [$APP_ID]"
        done <<< "$INSTALLED"

        local SEL
        SEL=$(echo -e "$MENU" | tfuzzel -d -p " 󰏗 Installed Flatpak ($COUNT) | ")

        [ -n "$SEL" ] || menu_close
        if is_back "$SEL"; then return; fi

        local APP_ID
        APP_ID=$(echo "$SEL" | sed -n 's/.*\[\([^]]*\)\].*/\1/p')
        [ -z "$APP_ID" ] && continue

        local FP_CHOICE
        FP_CHOICE=$(sw_actions "$APP_ID" "󰆴 Uninstall $APP_ID") || continue

        if [[ "$FP_CHOICE" == "Uninstall $APP_ID" ]]; then
            APP_ID="$APP_ID" $TERM_CMD bash -c '
                echo "Removing $APP_ID..."
                flatpak uninstall -y "$APP_ID"
                echo ""
                echo "Done!"
                read -p "Press Enter to close..."
            '
            sw_report remove "Package Browser" "$APP_ID" flatpak_app_installed "$APP_ID"
        fi
    done
}
