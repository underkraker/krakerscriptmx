#!/bin/bash
# KRAKER MASTER - ANTI MULTI-LOGIN (LIMITADOR)
# Detecta y asfixia a los usuarios abusivos que superan su límite

SOURCE_DIR=$(dirname "$(readlink -f "$0")")
[[ -f "$SOURCE_DIR/utils.sh" ]] && source "$SOURCE_DIR/utils.sh" || exit 1
USER_DB="/etc/kraker_users.db"

# Modo Instalador (Manual)
if [[ "$1" != "cron" ]]; then
    msg_header "LIMITADOR DE TRÁFICO (ANTI-ABUSO)"
    echo -e "${YELLOW}[*] Acoplando limitador al Watchdog Global...${NC}"
    
    # FIX: se purgan las líneas viejas (*/2 con pkill -u) y se deja UNA cada 5 min
    crontab -l 2>/dev/null | grep -v "KRAKER_AntiMulti.sh cron" | crontab - 2>/dev/null || true
    (crontab -l 2>/dev/null; echo "*/5 * * * * bash $SOURCE_DIR/KRAKER_AntiMulti.sh cron > /dev/null 2>&1") | crontab -
    
    echo -e "${GREEN}✔ SISTEMA ANTI-MULTILOGIN ACTIVADO EXITOSAMENTE!${NC}"
    echo -e "${CYAN}El Guardián revisará cada 5 minutos y cerrará solo las sesiones excedentes (sin matar al usuario entero).${NC}"
    echo -e "${BARRA}"
    sleep 3
    exit 0
fi

# Modo Ejecución (Cron Daemon)
[[ ! -f "$USER_DB" ]] && exit 0

while IFS='|' read -r user pass exp uuid limit; do
    # Evitar lineas vacias o corruptas
    [[ -z "$user" || -z "$limit" ]] && continue
    
    # Contar cuantas sesiones de dropbear/sshd tiene activas el usuario (pidiendo a ps)
    sesiones=$(ps -u "$user" -o comm= 2>/dev/null | grep -E "(dropbear|sshd)" | wc -l)

    # Tolerancia: dropbear a veces genera 2 subprocesos por conexión,
    # por lo que el límite real es (limit * 2).
    limite_real=$((limit * 2))

    if [[ "$sesiones" -gt "$limite_real" ]]; then
        # FIX: antes se hacía `pkill -u "$user"`, que mataba TODOS los procesos
        # del usuario (incluida su sesión VPN por Dropbear/Stunnel). Ahora solo
        # se cierran las sesiones excedentes, empezando por las más viejas.
        excedente=$((sesiones - limite_real))
        pids=$(ps -u "$user" -o pid=,comm=,etimes= 2>/dev/null \
               | awk '$2 ~ /dropbear|sshd/ {print $3 "\t" $1}' \
               | sort -n | cut -f2 | head -n "$excedente")
        for spid in $pids; do
            kill -9 "$spid" 2>/dev/null
        done
    fi
done < "$USER_DB"
