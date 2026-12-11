#!/bin/bash
# KRAKER MASTER - SSL GATEWAY MANAGER
# Gestión Avanzada de Protocolos SSL (Dual Mode: WS + Direct)

# Cargar Librerías
SOURCE_DIR=$(dirname "$(readlink -f "$0")")
[[ -f "$SOURCE_DIR/utils.sh" ]] && source "$SOURCE_DIR/utils.sh" || exit 1

setup_protocol() {
    msg_header "SSL GATEWAY (AUTO-SNI)"
    
    # Automatización: Detectamos la IP para el certificado (No más prompts innecesarios)
    echo -e "${YELLOW}[*] Generando SNI Automático de Seguridad...${NC}"
    local BUG=$(get_ip)
    [[ -z $BUG ]] && BUG="google.com"
    echo -e "${GREEN}[✔] SNI Detectado: $BUG${NC}"

    # 1. Liberar puerto 443 (donde escucha el Gateway)
    echo -e "${YELLOW}[*] Liberando puerto 443 y deteniendo conflictos...${NC}"
    systemctl stop apache2 nginx xray stunnel4 kraker-stunnel > /dev/null 2>&1
    fuser -k 443/tcp > /dev/null 2>&1
    sleep 1
    
    # 2. Detectar puerto de destino (Proactivo)
    local TARGET_PORT=0
    
    # Intentar detectar Dropbear/SSH (80, 143, 22)
    for p in 80 143 22; do
        if ss -lnpt | grep -q ":$p "; then
            TARGET_PORT=$p
            break
        fi
    done

    # Si no detectamos nada, intentamos iniciar Dropbear automáticamente
    if [[ $TARGET_PORT -eq 0 ]]; then
        echo -e "${YELLOW}[!] Iniciando Dropbear de respaldo...${NC}"
        systemctl start dropbear > /dev/null 2>&1
        sleep 1
        if ss -lnpt | grep -q ":80 "; then TARGET_PORT=80
        elif ss -lnpt | grep -q ":143 "; then TARGET_PORT=143
        elif ss -lnpt | grep -q ":22 "; then TARGET_PORT=22
        fi
    fi

    if [[ $TARGET_PORT -eq 0 ]]; then
        echo -e "${RED}[!] Error Fatal: No se detectó ningún servicio (SSH/Dropbear) para el túnel.${NC}"
        sleep 3 && return
    fi

    # 3. Generar Certificado
    mkdir -p /etc/ws_ssl
    openssl req -x509 -nodes -newkey rsa:2048 -keyout /etc/ws_ssl/server.key -out /etc/ws_ssl/server.crt -subj "/CN=$BUG" -days 365 2>/dev/null
    
    # (Desactivado) 4. Iniciar Python Gateway en segundo plano
    # screen -dmS "kraker_ssl" python3 "$SOURCE_DIR/KRAKER_SSL_Gateway.py" "443" "/etc/ws_ssl/server.crt" "/etc/ws_ssl/server.key" "127.0.0.1" "$TARGET_PORT"
    
    # 4. Iniciar Stunnel4 Nativo (Alta Velocidad)
    echo -e "${YELLOW}[*] Configurando Stunnel4 Nativo...${NC}"
    mkdir -p /etc/stunnel
    cat <<EOF > /etc/stunnel/kraker.conf
foreground = yes
pid = /var/run/stunnel-kraker.pid
cert = /etc/ws_ssl/server.crt
key = /etc/ws_ssl/server.key
client = no
socket = a:SO_REUSEADDR=1
socket = l:TCP_NODELAY=1
socket = r:TCP_NODELAY=1

[kraker_ssl]
accept = 443
connect = 127.0.0.1:$TARGET_PORT
EOF
    # FIX: Stunnel como servicio systemd (autoarranque + auto-reinicio).
    # Antes se lanzaba a mano y moría con cada purga/reinicio, dejando el
    # puerto 443 caído hasta que el watchdog lo repusiera.
    local STUNNEL_BIN=$(command -v stunnel4 || echo /usr/bin/stunnel4)
    cat << SVCEOF > /etc/systemd/system/kraker-stunnel.service
[Unit]
Description=KRAKER MASTER - SSL Gateway (Stunnel4)
After=network.target

[Service]
Type=simple
ExecStart=$STUNNEL_BIN /etc/stunnel/kraker.conf
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
SVCEOF
    systemctl daemon-reload
    systemctl enable kraker-stunnel > /dev/null 2>&1
    systemctl restart kraker-stunnel > /dev/null 2>&1
    
    sleep 2
    if netstat -tunlp | grep -q ":443 "; then
        echo -e "${GREEN}[✔] KRAKER MASTER - Gateway Dual Activo en Puerto 443${NC}"
        echo -e "${YELLOW}[*] Redirección interna: Puerto $TARGET_PORT${NC}"
    else
        echo -e "${RED}[✘] Error: El Gateway no pudo iniciar en el puerto 443.${NC}"
        echo -e "${YELLOW}[!] Revisa si hay otro servicio usando el puerto o los logs.${NC}"
    fi
    sleep 3
}

stop_protocol() {
    msg_header "SSL GATEWAY STOP"
    # screen -X -S "kraker_ssl" quit > /dev/null 2>&1
    # FIX: primero se detiene el servicio systemd (si está instalado)
    if [[ -f /etc/systemd/system/kraker-stunnel.service ]]; then
        systemctl stop kraker-stunnel > /dev/null 2>&1
    fi
    if [ -f /var/run/stunnel-kraker.pid ]; then
        kill $(cat /var/run/stunnel-kraker.pid) > /dev/null 2>&1
        rm -f /var/run/stunnel-kraker.pid
    fi
    killall stunnel4 > /dev/null 2>&1
    fuser -k 443/tcp > /dev/null 2>&1
    echo -e "${GREEN}[✔] Servicio KRAKER SSL detenido.${NC}"
    sleep 2
}

menu() {
    msg_header "SSL GATEWAY MENU"
    echo -e "${GREEN}[1] > ${YELLOW}INICIAR GATEWAY DUAL (WS+Direct)${NC}"
    echo -e "${GREEN}[2] > ${YELLOW}DETENER GATEWAY${NC}"
    echo -e "${GREEN}[3] > ${YELLOW}MONITOR DE LOGS${NC}"
    echo -e "${BARRA}"
    echo -e "${GREEN}[0] > ${RED}SALIR${NC}"
    read -p "Alternativa: " OPC
    case $OPC in
        1) setup_protocol ; menu ;;
        2) stop_protocol ; menu ;;
        3) screen -r kraker_ssl ; menu ;;
        0) exit ;;
        *) menu ;;
    esac
}

# Install Deps
install_deps screen openssl net-tools psmisc python3 stunnel4
menu
