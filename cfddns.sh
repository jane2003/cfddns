#!/bin/sh
# ==============================================================================
# Cloudflare 优选 IP & DDNS 一键脚本 (完整修正版)
# ------------------------------------------------------------------------------
# 使用方法：
#   1. 一键安装并进入菜单：
#        bash cfddns.sh          或  curl ... | bash
#   2. 非交互执行（供 crontab 调用）：
#        /root/cfddns.sh run
#   3. 仅安装依赖/核心：
#        /root/cfddns.sh install
# ==============================================================================

# 安装目标路径（一键安装后固定位置）
INSTALL_PATH="/root/cfddns.sh"
CONFIG_DIR="/etc/cf_ddns"
CONFIG_FILE="${CONFIG_DIR}/config.conf"
WORK_DIR="/tmp/cf_speedtest"
CRON_LOG="/var/log/cf_ddns.log"

# 当前脚本真实路径
SCRIPT_PATH="$(readlink -f "$0" 2>/dev/null || realpath "$0" 2>/dev/null || echo "$0")"

RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
BLUE="\033[36m"
PLAIN="\033[0m"
BOLD="\033[1m"
NL='
'

# ------------------------------------------------------------------------------
# 一键自安装（把当前脚本复制到固定位置）
# ------------------------------------------------------------------------------
self_install() {
    mkdir -p "$CONFIG_DIR"
    if [ "$SCRIPT_PATH" != "$INSTALL_PATH" ]; then
        cp -f "$SCRIPT_PATH" "$INSTALL_PATH"
        chmod +x "$INSTALL_PATH"
        SCRIPT_PATH="$INSTALL_PATH"
        echo -e "${GREEN}>>> 脚本已安装到 ${INSTALL_PATH}${PLAIN}"
    else
        chmod +x "$INSTALL_PATH"
    fi
}

# ------------------------------------------------------------------------------
# 1. 依赖 + CloudflareST 核心
# ------------------------------------------------------------------------------
install_dependencies() {
    echo -e "${YELLOW}>>> 正在检测并安装系统依赖...${PLAIN}"

    if command -v opkg >/dev/null 2>&1; then
        opkg update >/dev/null 2>&1
        opkg install curl jq ca-certificates tar 2>/dev/null
        opkg install bind-tools 2>/dev/null || opkg install bind-dig 2>/dev/null || opkg install drill 2>/dev/null || true
    elif command -v apt-get >/dev/null 2>&1; then
        apt-get update -y >/dev/null 2>&1
        apt-get install -y curl jq ca-certificates tar dnsutils cron >/dev/null 2>&1
    elif command -v yum >/dev/null 2>&1; then
        yum install -y curl jq ca-certificates tar bind-utils cronie >/dev/null 2>&1
    elif command -v apk >/dev/null 2>&1; then
        apk update >/dev/null 2>&1
        apk add curl jq ca-certificates tar bind-tools >/dev/null 2>&1
    fi

    local arch
    arch=$(uname -m)
    case "$arch" in
        x86_64|amd64)   BIN_ARCH="amd64" ;;
        aarch64|arm64)  BIN_ARCH="arm64" ;;
        armv7l|armhf)   BIN_ARCH="armv7" ;;
        i386|i686)      BIN_ARCH="386" ;;
        *)              BIN_ARCH="amd64" ;;
    esac

    mkdir -p "$WORK_DIR"
    local need_download=0
    if [ ! -x "${CONFIG_DIR}/CloudflareST" ]; then
        need_download=1
    fi

    if [ "$need_download" -eq 1 ]; then
        echo -e "${YELLOW}>>> 正在下载 CloudflareSpeedTest (${BIN_ARCH})...${PLAIN}"
        local tar_file="${WORK_DIR}/cfst.tar.gz"
        rm -f "$tar_file"

        if curl -sSL -k --connect-timeout 15 --max-time 120 \
            "https://github.com/XIU2/CloudflareSpeedTest/releases/latest/download/CloudflareST_linux_${BIN_ARCH}.tar.gz" \
            -o "$tar_file" && [ -s "$tar_file" ]; then

            rm -f "${WORK_DIR}/CloudflareST" "${CONFIG_DIR}/CloudflareST"
            tar -zxf "$tar_file" -C "$WORK_DIR" 2>/dev/null

            local found_bin
            found_bin=$(find "$WORK_DIR" -type f -name "CloudflareST" 2>/dev/null | head -n 1)

            if [ -n "$found_bin" ] && [ -f "$found_bin" ]; then
                mv -f "$found_bin" "${CONFIG_DIR}/CloudflareST"
                chmod +x "${CONFIG_DIR}/CloudflareST"
                rm -rf "${WORK_DIR:?}/"*
                echo -e "${GREEN}>>> 测速核心安装成功！${PLAIN}"
            else
                echo -e "${RED}>>> 解压后未找到 CloudflareST 二进制！${PLAIN}"
            fi
        else
            echo -e "${RED}>>> 测速核心下载失败，请检查网络或手动放置到 ${CONFIG_DIR}/CloudflareST${PLAIN}"
        fi
    else
        echo -e "${GREEN}>>> 测速核心已存在，跳过下载。${PLAIN}"
    fi
}

# ------------------------------------------------------------------------------
# 2. 配置读写
# ------------------------------------------------------------------------------
load_config() {
    if [ -f "$CONFIG_FILE" ]; then
        # shellcheck source=/dev/null
        . "$CONFIG_FILE"
    fi
    : "${CF_EMAIL:=}"
    : "${CF_API_KEY:=}"
    : "${CF_ZONE_ID:=}"
    : "${DOMAINS:=cf.example.com}"
    : "${IP_SOURCE_TYPE:=proxy}"
    : "${PROXY_POOL_URL:=prip.zbs338.com}"
    : "${SPEED_PORT:=443}"
    : "${MAX_IPS:=2}"
    : "${TG_BOT_TOKEN:=}"
    : "${TG_CHAT_ID:=}"
    : "${CRON_TIME:=0 6 * * *}"
}

save_config() {
    cat > "$CONFIG_FILE" << EOF
CF_EMAIL="${CF_EMAIL}"
CF_API_KEY="${CF_API_KEY}"
CF_ZONE_ID="${CF_ZONE_ID}"
DOMAINS="${DOMAINS}"
IP_SOURCE_TYPE="${IP_SOURCE_TYPE}"
PROXY_POOL_URL="${PROXY_POOL_URL}"
SPEED_PORT="${SPEED_PORT}"
MAX_IPS="${MAX_IPS}"
TG_BOT_TOKEN="${TG_BOT_TOKEN}"
TG_CHAT_ID="${TG_CHAT_ID}"
CRON_TIME="${CRON_TIME}"
EOF
    chmod 600 "$CONFIG_FILE" 2>/dev/null || true
}

# ------------------------------------------------------------------------------
# 3. 交互：端口选择
# ------------------------------------------------------------------------------
select_port_menu() {
    echo -e "\n${BOLD}${BLUE}--- 测速端口选择 ---${PLAIN}"
    echo -e "  ${GREEN}1.${PLAIN} 443  (HTTPS 常用)"
    echo -e "  ${GREEN}2.${PLAIN} 8443 (HTTPS)"
    echo -e "  ${GREEN}3.${PLAIN} 2053 (HTTPS)"
    echo -e "  ${GREEN}4.${PLAIN} 2083 (HTTPS)"
    echo -e "  ${GREEN}5.${PLAIN} 2087 (HTTPS)"
    echo -e "  ${GREEN}6.${PLAIN} 2096 (HTTPS)"
    echo -e "  ${GREEN}7.${PLAIN} 80   (HTTP 常用)"
    echo -e "  ${GREEN}8.${PLAIN} 8080 (HTTP)"
    echo -e "  ${GREEN}9.${PLAIN} 8880 (HTTP)"
    echo -e "  ${GREEN}10.${PLAIN} 2052 (HTTP)"
    echo -e "  ${GREEN}11.${PLAIN} 2082 (HTTP)"
    echo -e "  ${GREEN}12.${PLAIN} 2086 (HTTP)"
    echo -e "  ${GREEN}13.${PLAIN} 2095 (HTTP)"
    echo -e "  ${GREEN}14.${PLAIN} 自定义任意端口"
    printf '%s' "请选择端口编号 [1-14] (当前: ${SPEED_PORT:-443}): "; read -r port_choice

    case "$port_choice" in
        1)  SPEED_PORT="443" ;;
        2)  SPEED_PORT="8443" ;;
        3)  SPEED_PORT="2053" ;;
        4)  SPEED_PORT="2083" ;;
        5)  SPEED_PORT="2087" ;;
        6)  SPEED_PORT="2096" ;;
        7)  SPEED_PORT="80" ;;
        8)  SPEED_PORT="8080" ;;
        9)  SPEED_PORT="8880" ;;
        10) SPEED_PORT="2052" ;;
        11) SPEED_PORT="2082" ;;
        12) SPEED_PORT="2086" ;;
        13) SPEED_PORT="2095" ;;
        14)
            printf '%s' "请输入自定义端口号 (1-65535): "; read -r custom_port
            if [ -n "$custom_port" ] && [ "$custom_port" -ge 1 ] 2>/dev/null && [ "$custom_port" -le 65535 ] 2>/dev/null; then
                SPEED_PORT="$custom_port"
            else
                echo -e "${YELLOW}>>> 端口无效，保持原值 ${SPEED_PORT}${PLAIN}"
            fi
            ;;
        *)  echo -e "${YELLOW}>>> 未更改端口，保持 ${SPEED_PORT}${PLAIN}" ;;
    esac
}

# ------------------------------------------------------------------------------
# 4. 交互：多域名设置（最多 10 个）
# ------------------------------------------------------------------------------
menu_set_domains() {
    echo -e "\n${BOLD}${BLUE}--- 目标域名管理 (最多 10 个) ---${PLAIN}"
    echo -e "当前域名列表:"
    local idx=1
    for d in $DOMAINS; do
        echo -e "  [$idx] $d"
        idx=$((idx + 1))
    done
    echo -e "----------------------------------------------------"
    echo -e "请输入域名，多个用【空格】分隔 (上限 10 个，直接回车保持不变):"
    printf '%s' "输入域名: "; read -r input_domains
    if [ -n "$input_domains" ]; then
        local count=0
        local validated_domains=""
        for d in $input_domains; do
            count=$((count + 1))
            [ "$count" -le 10 ] && validated_domains="${validated_domains} ${d}"
        done
        DOMAINS=$(echo "$validated_domains" | xargs)
        echo -e "${GREEN}>>> 域名已更新 (共 $(echo "$DOMAINS" | wc -w) 个)${PLAIN}"
    fi
}

# ------------------------------------------------------------------------------
# 5. 交互：完整配置向导
# ------------------------------------------------------------------------------
menu_set_config() {
    load_config
    clear
    echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
    echo -e "${BOLD}${GREEN}         Cloudflare 优选 & DDNS 参数配置向导          ${PLAIN}"
    echo -e "${BOLD}${BLUE}====================================================${PLAIN}"

    printf '%s' "1. Cloudflare 登录邮箱 (当前: ${CF_EMAIL:-未设置}): "; read -r input_email
    [ -n "$input_email" ] && CF_EMAIL="$input_email"

    printf '%s' "2. Cloudflare Global API Key (当前: ${CF_API_KEY:-未设置}): "; read -r input_key
    [ -n "$input_key" ] && CF_API_KEY="$input_key"

    printf '%s' "3. Cloudflare Zone ID (当前: ${CF_ZONE_ID:-未设置}): "; read -r input_zone
    [ -n "$input_zone" ] && CF_ZONE_ID="$input_zone"

    menu_set_domains

    echo -e "\n4. IP 来源类型:"
    echo -e "  ${GREEN}1.${PLAIN} 反代 IP 池"
    echo -e "  ${GREEN}2.${PLAIN} 官方 IPv4 段"
    printf '%s' "请选择 [1-2] (当前: ${IP_SOURCE_TYPE}): "; read -r choice_type
    case "$choice_type" in
        1) IP_SOURCE_TYPE="proxy" ;;
        2) IP_SOURCE_TYPE="official" ;;
    esac

    if [ "$IP_SOURCE_TYPE" = "proxy" ]; then
        printf '%s' "反代 IP 池地址 (默认: prip.zbs338.com): "; read -r input_pool
        PROXY_POOL_URL="${input_pool:-${PROXY_POOL_URL:-prip.zbs338.com}}"
    fi

    select_port_menu

    printf '%s' "写入 DDNS 的最佳 IP 数量 [建议 1-3] (当前: ${MAX_IPS:-2}): "; read -r input_max
    if [ -n "$input_max" ] && [ "$input_max" -ge 1 ] 2>/dev/null; then
        MAX_IPS="$input_max"
    else
        MAX_IPS="${MAX_IPS:-2}"
    fi

    echo -e "\n--- Telegram 推送 (留空不开启) ---"
    printf '%s' "Bot Token (当前: ${TG_BOT_TOKEN:-未设置}): "; read -r input_tg_token
    [ -n "$input_tg_token" ] && TG_BOT_TOKEN="$input_tg_token"

    printf '%s' "Chat ID (当前: ${TG_CHAT_ID:-未设置}): "; read -r input_tg_chat
    [ -n "$input_tg_chat" ] && TG_CHAT_ID="$input_tg_chat"

    save_config
    echo -e "\n${GREEN}>>> 配置已保存至 ${CONFIG_FILE}${PLAIN}"
    printf '%s' "按任意键返回主菜单..."; read -r _
}

# ------------------------------------------------------------------------------
# 6. 交互：定时任务
# ------------------------------------------------------------------------------
menu_set_cron() {
    load_config
    clear
    echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
    echo -e "${BOLD}${GREEN}               定时任务 (Crontab) 设置               ${PLAIN}"
    echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
    echo -e "  当前: ${YELLOW}${CRON_TIME}${PLAIN}"
    echo -e "----------------------------------------------------"
    echo -e "  ${GREEN}1.${PLAIN} 每天 06:00 执行 (推荐)"
    echo -e "  ${GREEN}2.${PLAIN} 自定义 Cron 表达式"
    echo -e "  ${GREEN}3.${PLAIN} 关闭定时任务"
    echo -e "  ${GREEN}0.${PLAIN} 返回"
    echo -e "----------------------------------------------------"
    printf '%s' "请选择 [0-3]: "; read -r cron_choice

    case "$cron_choice" in
        1)
            CRON_TIME="0 6 * * *"
            save_config
            apply_cron
            ;;
        2)
            printf '%s' "请输入 5 段式 Cron (如 0 6 * * *): "; read -r user_cron
            if [ -n "$user_cron" ]; then
                CRON_TIME="$user_cron"
                save_config
                apply_cron
            fi
            ;;
        3)
            crontab -l 2>/dev/null | grep -vF "${INSTALL_PATH}" | crontab -
            echo -e "${YELLOW}>>> 已关闭定时任务${PLAIN}"
            ;;
        0) return ;;
    esac
    printf '%s' "按任意键返回主菜单..."; read -r _
}

apply_cron() {
    chmod +x "$INSTALL_PATH" 2>/dev/null || true
    (crontab -l 2>/dev/null | grep -vF "${INSTALL_PATH}"; \
     echo "${CRON_TIME} ${INSTALL_PATH} run >> ${CRON_LOG} 2>&1") | crontab -

    if [ -x /etc/init.d/cron ]; then
        /etc/init.d/cron restart >/dev/null 2>&1
        /etc/init.d/cron enable >/dev/null 2>&1
    elif command -v systemctl >/dev/null 2>&1; then
        systemctl restart cron 2>/dev/null || systemctl restart crond 2>/dev/null
    fi
    echo -e "${GREEN}>>> 定时任务已更新为 [${CRON_TIME}]${PLAIN}"
}

# ------------------------------------------------------------------------------
# 7. 核心：测速 + 多域名 DDNS（纯非交互）
# ------------------------------------------------------------------------------
send_telegram() {
    local text="$1"
    if [ -n "$TG_BOT_TOKEN" ] && [ -n "$TG_CHAT_ID" ]; then
        curl -s -k -X POST "https://api.telegram.org/bot${TG_BOT_TOKEN}/sendMessage" \
            --data-urlencode "chat_id=${TG_CHAT_ID}" \
            --data-urlencode "parse_mode=HTML" \
            --data-urlencode "text=${text}" >/dev/null 2>&1
    fi
}

run_workflow() {
    load_config

    if [ -z "$CF_EMAIL" ] || [ -z "$CF_API_KEY" ] || [ -z "$CF_ZONE_ID" ] || [ -z "$DOMAINS" ]; then
        echo -e "${RED}[!] 错误：未配置 邮箱 / API Key / Zone ID / 域名，请先运行配置向导。${PLAIN}"
        return 1
    fi

    if [ ! -x "${CONFIG_DIR}/CloudflareST" ]; then
        install_dependencies
        if [ ! -x "${CONFIG_DIR}/CloudflareST" ]; then
            echo -e "${RED}[!] 测速核心不可用，流程终止。${PLAIN}"
            send_telegram "❌ <b>Cloudflare DDNS 更新失败</b>${NL}原因: 测速核心缺失。"
            return 1
        fi
    fi

    mkdir -p "$WORK_DIR"
    cd "$WORK_DIR" || return 1
    rm -f ip.txt ip_raw.txt result.csv

    echo -e "${GREEN}====================================================${PLAIN}"
    echo -e "${GREEN}[+] 正在获取测速 IP 列表...${PLAIN}"

    if [ "$IP_SOURCE_TYPE" = "proxy" ]; then
        echo -e "来源: ${YELLOW}反代 IP 池 (${PROXY_POOL_URL})${PLAIN}"
        curl -sL -k -m 15 "http://${PROXY_POOL_URL}" -o ip_raw.txt 2>/dev/null || \
        curl -sL -k -m 15 "https://${PROXY_POOL_URL}" -o ip_raw.txt 2>/dev/null

        if [ -s ip_raw.txt ] && grep -qE '([0-9]{1,3}\.){3}[0-9]{1,3}' ip_raw.txt 2>/dev/null; then
            grep -oE '([0-9]{1,3}\.){3}[0-9]{1,3}' ip_raw.txt | sort -u > ip.txt
        else
            echo -e "${YELLOW}>>> HTTP 未获取到 IP，尝试 DNS 解析...${PLAIN}"
            if command -v dig >/dev/null 2>&1; then
                dig +short A "${PROXY_POOL_URL}" 2>/dev/null | grep -E '([0-9]{1,3}\.){3}[0-9]{1,3}' > ip.txt
            elif command -v nslookup >/dev/null 2>&1; then
                nslookup "${PROXY_POOL_URL}" 2>/dev/null | awk '/^Address: / {print $2}' | grep -E '([0-9]{1,3}\.){3}[0-9]{1,3}' > ip.txt
            fi
        fi
    else
        echo -e "来源: ${YELLOW}Cloudflare 官方 IPv4 段${PLAIN}"
        curl -s -k --connect-timeout 10 --max-time 30 "https://www.cloudflare.com/ips-v4" -o ip.txt
        sed -i '/^$/d' ip.txt 2>/dev/null || true
        # 在线获取失败（如被墙）时，用内置 CF 官方 IPv4 段兜底
        if [ ! -s ip.txt ]; then
            cat > ip.txt << 'EOF'
173.245.48.0/20
103.21.244.0/22
103.22.200.0/22
103.31.4.0/22
141.101.64.0/18
108.162.192.0/18
190.93.240.0/20
188.114.96.0/20
197.234.240.0/22
198.41.128.0/17
162.158.0.0/15
104.16.0.0/13
104.24.0.0/14
172.64.0.0/13
131.0.72.0/22
EOF
            echo -e "${YELLOW}>>> 在线获取失败，已使用内置 CF 官方 IPv4 段。${PLAIN}"
        fi
    fi

    local ip_count
    ip_count=$(wc -l < ip.txt 2>/dev/null | tr -d ' ' || echo 0)
    if [ -z "$ip_count" ] || [ "$ip_count" -eq 0 ]; then
        echo -e "${RED}[!] 未获取到待测 IP，流程终止！${PLAIN}"
        send_telegram "❌ <b>Cloudflare DDNS 更新失败</b>${NL}原因: 未获取到待测 IP 列表。"
        return 1
    fi
    echo -e "成功加载 ${GREEN}${ip_count}${PLAIN} 条 IP/段。"

    echo -e "${GREEN}[+] 开始测速 (端口: ${SPEED_PORT})...${PLAIN}"

    # 关键修正：端口用 -tp，显示数量用 -p 0（非交互）
    local threads=100
    if [ -f /proc/meminfo ]; then
        local mem_kb
        mem_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null || echo 999999)
        [ "$mem_kb" -lt 512000 ] && threads=50
    fi

    DOMAIN_COUNT=$(echo "$DOMAINS" | wc -w | tr -d ' ')

    "${CONFIG_DIR}/CloudflareST" \
        -f ip.txt \
        -tp "$SPEED_PORT" \
        -t 4 \
        -dn "$DOMAIN_COUNT" \
        -tl 280 \
        -n "$threads" \
        -p 0 \
        -o result.csv

    if [ ! -s result.csv ] || [ "$(wc -l < result.csv)" -le 1 ]; then
        echo -e "${RED}[!] 测速无有效结果。${PLAIN}"
        send_telegram "❌ <b>Cloudflare DDNS 更新失败</b>${NL}原因: 测速无可用节点。"
        return 1
    fi

    BEST_IPS=$(tail -n +2 result.csv | head -n "$DOMAIN_COUNT" | awk -F, '{print $1}' | tr -d '\r')
    if [ -z "$BEST_IPS" ]; then
        echo -e "${RED}[!] 无法提取有效 IP。${PLAIN}"
        return 1
    fi

    echo -e "\n${BOLD}${GREEN}>>> 测速优选结果：${PLAIN}"
    echo -e "----------------------------------------------------"
    printf "%-18s %-12s %-12s\n" "IP 地址" "延迟" "下载速度"
    tail -n +2 result.csv | head -n "$DOMAIN_COUNT" | awk -F, '{printf "%-18s %-12s %-12s\n", $1, $5" ms", $6" MB/s"}'
    echo -e "----------------------------------------------------"

    local domain_ip_summary=""
    local any_success=0

    local di=1
    for target_domain in $DOMAINS; do
        echo -e "\n${GREEN}[+] 同步域名 A 记录: [${target_domain}]${PLAIN}"
        local ip
        ip=$(echo "$BEST_IPS" | sed -n "${di}p")
        [ -z "$ip" ] && ip=$(echo "$BEST_IPS" | sed -n '1p')
        domain_ip_summary="${domain_ip_summary}• <code>${target_domain}</code> → <code>${ip}</code>${NL}"

        local existing_records
        existing_records=$(curl -s -k -X GET \
            "https://api.cloudflare.com/client/v4/zones/${CF_ZONE_ID}/dns_records?name=${target_domain}&type=A" \
            -H "X-Auth-Email: ${CF_EMAIL}" \
            -H "X-Auth-Key: ${CF_API_KEY}" \
            -H "Content-Type: application/json")

        local record_ids
        record_ids=$(echo "$existing_records" | jq -r '.result[].id // empty' 2>/dev/null)
        for record_id in $record_ids; do
            curl -s -k -X DELETE \
                "https://api.cloudflare.com/client/v4/zones/${CF_ZONE_ID}/dns_records/${record_id}" \
                -H "X-Auth-Email: ${CF_EMAIL}" \
                -H "X-Auth-Key: ${CF_API_KEY}" \
                -H "Content-Type: application/json" >/dev/null
        done

        local res
            res=$(curl -s -k -X POST \
                "https://api.cloudflare.com/client/v4/zones/${CF_ZONE_ID}/dns_records" \
                -H "X-Auth-Email: ${CF_EMAIL}" \
                -H "X-Auth-Key: ${CF_API_KEY}" \
                -H "Content-Type: application/json" \
                --data "{\"type\":\"A\",\"name\":\"${target_domain}\",\"content\":\"${ip}\",\"ttl\":60,\"proxied\":false}")

            local success
            success=$(echo "$res" | jq -r '.success' 2>/dev/null)
            if [ "$success" = "true" ]; then
                echo -e "  -> ${GREEN}[成功]${PLAIN} ${ip}"
                any_success=1
            else
                local err_msg
                err_msg=$(echo "$res" | jq -r '.errors[0].message // "未知错误"' 2>/dev/null)
                echo -e "  -> ${RED}[失败]${PLAIN} ${ip}: ${err_msg}"
            fi
        di=$((di+1))
    done

    local now_time
    now_time=$(date "+%Y-%m-%d %H:%M:%S")
    local source_desc="${IP_SOURCE_TYPE}"
    [ "$IP_SOURCE_TYPE" = "proxy" ] && source_desc="proxy (${PROXY_POOL_URL})"

    local tg_msg="🚀 <b>Cloudflare DDNS 优选 IP 已更新</b>${NL}${NL}"
    tg_msg="${tg_msg}🌐 <b>域名 → IP:</b>${NL}${domain_ip_summary}${NL}"
    tg_msg="${tg_msg}🕒 <b>时间:</b> ${now_time}${NL}"
    tg_msg="${tg_msg}📡 <b>来源:</b> ${source_desc}${NL}"
    tg_msg="${tg_msg}🔌 <b>端口:</b> ${SPEED_PORT}${NL}"


    if [ "$any_success" -eq 1 ]; then
        send_telegram "$tg_msg"
        echo -e "\n${BOLD}${GREEN}>>> 全部域名更新完成！[${now_time}]${PLAIN}"
    else
        send_telegram "❌ <b>Cloudflare DDNS 更新失败</b>${NL}所有记录写入失败，请检查 API 权限。"
        echo -e "\n${RED}>>> 更新失败，请检查 API Token / Zone ID 权限。${PLAIN}"
        return 1
    fi
}

# ------------------------------------------------------------------------------
# 8. 查看状态 / 卸载
# ------------------------------------------------------------------------------
view_status() {
    load_config
    clear
    echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
    echo -e "${BOLD}${GREEN}               当前运行状态与参数配置                 ${PLAIN}"
    echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
    echo -e "  脚本路径:      ${GREEN}${INSTALL_PATH}${PLAIN}"
    echo -e "  域名列表:      ${GREEN}${DOMAINS:-未配置}${PLAIN}"
    echo -e "  Zone ID:       ${GREEN}${CF_ZONE_ID:-未配置}${PLAIN}"
    if [ -n "$CF_EMAIL" ] && [ -n "$CF_API_KEY" ]; then
        key_prefix=$(printf '%s' "$CF_API_KEY" | cut -c1-6)
        key_suffix=$(printf '%s' "$CF_API_KEY" | cut -c$(( ${#CF_API_KEY} - 3 ))-)
        echo -e "  邮箱/API Key:  ${GREEN}${CF_EMAIL} / ${key_prefix}******${key_suffix}${PLAIN}"
    else
        echo -e "  邮箱/API Key:  ${RED}未配置${PLAIN}"
    fi
    echo -e "  IP 来源:       ${YELLOW}${IP_SOURCE_TYPE}${PLAIN}"
    echo -e "  反代池:        ${YELLOW}${PROXY_POOL_URL}${PLAIN}"
    echo -e "  测速端口:      ${GREEN}${SPEED_PORT}${PLAIN}"
    echo -e "  优选数量:      ${GREEN}${MAX_IPS}${PLAIN}"
    echo -e "  定时任务:      ${GREEN}${CRON_TIME}${PLAIN}"
    echo -e "  TG 推送:       $([ -n "$TG_BOT_TOKEN" ] && echo -e "${GREEN}已启用${PLAIN}" || echo -e "${RED}未配置${PLAIN}")"
    echo -e "  测速核心:      $([ -x "${CONFIG_DIR}/CloudflareST" ] && echo -e "${GREEN}已安装${PLAIN}" || echo -e "${RED}缺失${PLAIN}")"
    echo -e "----------------------------------------------------"
    if [ -f "$CRON_LOG" ]; then
        echo -e "${BOLD}最近日志摘要:${PLAIN}"
        tail -n 12 "$CRON_LOG" 2>/dev/null || true
    else
        echo -e "${YELLOW}暂无运行日志${PLAIN}"
    fi
    echo -e "----------------------------------------------------"
    printf '%s' "按任意键返回主菜单..."; read -r _
}

uninstall_all() {
    printf '%s' "确定彻底卸载并删除所有配置吗？[y/N]: "; read -r confirm
    case "$confirm" in [yY])
        crontab -l 2>/dev/null | grep -vF "${INSTALL_PATH}" | crontab -
        rm -rf "$CONFIG_DIR" "$WORK_DIR" "$CRON_LOG" "$INSTALL_PATH"
        echo -e "${GREEN}>>> 已全部清理完毕！${PLAIN}"
            exit 0
            ;;
    esac
}

# ------------------------------------------------------------------------------
# 9. 主菜单（仅配置时交互）
# ------------------------------------------------------------------------------
main_menu() {
    while true; do
        clear
        echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
        echo -e "${BOLD}${GREEN}      Cloudflare 优选 IP & DDNS 一键管理系统        ${PLAIN}"
        echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
        echo -e "  ${GREEN}1.${PLAIN} 立即运行测速并更新 DDNS"
        echo -e "  ${GREEN}2.${PLAIN} 设置 / 修改配置 (Token / Zone / 域名 / 端口等)"
        echo -e "  ${GREEN}3.${PLAIN} 设置 / 管理定时任务"
        echo -e "  ${GREEN}4.${PLAIN} 查看当前配置与日志"
        echo -e "  ${GREEN}5.${PLAIN} 重新安装依赖与测速核心"
        echo -e "  ${GREEN}6.${PLAIN} 彻底卸载"
        echo -e "  ${GREEN}0.${PLAIN} 退出"
        echo -e "${BOLD}${BLUE}====================================================${PLAIN}"
        printf '%s' "请输入选项 [0-6]: "; read -r menu_num || break

        case "$menu_num" in
            1)
                run_workflow
                printf '%s' "按任意键返回主菜单..."; read -r _
                ;;
            2) menu_set_config ;;
            3) menu_set_cron ;;
            4) view_status ;;
            5)
                rm -f "${CONFIG_DIR}/CloudflareST"
                install_dependencies
                printf '%s' "按任意键返回主菜单..."; read -r _
                ;;
            6) uninstall_all ;;
            0) exit 0 ;;
            *)
                echo -e "${RED}输入有误，请输入 0-6！${PLAIN}"
                sleep 1
                ;;
        esac
    done
}

# ==============================================================================
# 入口
# ==============================================================================
case "${1:-}" in
    run)
        # 纯非交互模式（crontab 调用）
        run_workflow
        ;;
    install)
        # 仅安装脚本 + 依赖
        self_install
        install_dependencies
        echo -e "${GREEN}>>> 安装完成。运行 ${INSTALL_PATH} 进入配置菜单。${PLAIN}"
        ;;
    *)
        # 默认：自安装后进入交互菜单（仅配置时需要人机交互）
        self_install
        if [ -t 0 ]; then
            main_menu
        else
            echo -e "${YELLOW}>>> 检测到非交互终端（如 curl | bash 安装），不进入菜单。${PLAIN}"
            echo -e "${YELLOW}>>> 请运行: bash ${INSTALL_PATH}  进入配置菜单${PLAIN}"
            echo -e "${YELLOW}>>> 或运行: bash ${INSTALL_PATH} run  非交互执行一次${PLAIN}"
        fi
        ;;
esac
