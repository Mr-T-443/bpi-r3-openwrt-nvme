#!/bin/sh
# Banana Pi BPI-R3 Hardware, Fan/PWM, LED & GPIO Control Utility
# Note on onboard 5V/12V power headers:
#   - CN34 (XH2.54 4-pin 5V/12V) & VH3.96 (2-pin 12V) are hardwired always-on power rails in BPI-R3 hardware.
#   - CN23 (3-pin PWM fan) & CN22 (2-pin fan) run 5V (default R317) or 12V (R318) and are PWM-controlled via pwm-fan (inverted: 255=off, 0=full).
#   - Use PWM1 (26-pin header Pin 7) or any free GPIO on gpiochip0 to switch external 5V/12V MOSFET/relay loads.

set -e

find_fan_pwm() {
	for h in /sys/devices/platform/pwm-fan/hwmon/hwmon*; do
		[ -w "$h/pwm1" ] && { echo "$h/pwm1"; return 0; }
	done
	return 1
}

cmd_status() {
	echo "=== Temperatures ==="
	[ -r /sys/class/thermal/thermal_zone0/temp ] && \
		awk '{printf "CPU SoC : %.1f C\n", $1/1000}' /sys/class/thermal/thermal_zone0/temp
	for h in /sys/class/hwmon/hwmon*; do
		[ -r "$h/name" ] || continue
		name=$(cat "$h/name")
		if [ "$name" = "nvme" ] && [ -r "$h/temp1_input" ]; then
			awk '{printf "NVMe SSD: %.1f C\n", $1/1000}' "$h/temp1_input"
		fi
	done

	echo "=== Fan PWM (CN23 / CN22 — 5V default R317, 12V R318; inverted 255=off, 0=full) ==="
	if PWM=$(find_fan_pwm); then
		echo "Path: $PWM | Current value: $(cat "$PWM")"
	else
		echo "pwm-fan hwmon node not found"
	fi
	for tp in /sys/class/thermal/thermal_zone0/trip_point_*_temp; do
		[ -r "$tp" ] || continue
		tname=$(basename "$tp")
		ttype=$(cat "${tp%_temp}_type" 2>/dev/null || echo "")
		awk -v n="$tname" -v t="$ttype" '{printf "  %-18s (%s): %.1f C\n", n, t, $1/1000}' "$tp"
	done

	echo "=== Onboard Connectors & Controllers ==="
	echo "GPIO : $(gpiodetect 2>/dev/null || echo 'gpiodetect missing')"
	echo "I2C  :"
	i2cdetect -l 2>/dev/null | sed 's/^/  /' || true
	echo "PWM  : $(ls -d /sys/class/pwm/pwmchip* 2>/dev/null | tr '\n' ' ')"
	echo "UART : $(ls /dev/ttyS* 2>/dev/null | tr '\n' ' ')"
	echo "SPI  : $(ls /dev/spidev* 2>/dev/null | tr '\n' ' ' || echo 'none bound')"
	echo "RTC  : $(ls /dev/rtc* 2>/dev/null | tr '\n' ' ' || echo 'not connected')"
	echo "LEDs : $(ls /sys/class/leds/ 2>/dev/null | tr '\n' ' ')"
	echo "Power Rails: CN34 (XH2.54 5V/12V) & VH3.96 (12V) = hardwired always-on DC rails"
}

cmd_fan() {
	PWM=$(find_fan_pwm) || { echo "ERROR: pwm-fan not found"; exit 1; }
	case "${1:-}" in
		full) echo 0 > "$PWM"; echo "Fan set to FULL (pwm1=0)" ;;
		high) echo 48 > "$PWM"; echo "Fan set to HIGH (pwm1=48)" ;;
		med)  echo 96 > "$PWM"; echo "Fan set to MEDIUM (pwm1=96)" ;;
		low)  echo 160 > "$PWM"; echo "Fan set to LOW (pwm1=160)" ;;
		off)  echo 255 > "$PWM"; echo "Fan set to OFF (pwm1=255)" ;;
		[0-9]*)
			echo "$1" > "$PWM"
			echo "Fan pwm1 set to $1 (inverted: 0=full, 255=off)"
			;;
		*)
			echo "Usage: $0 fan <full|high|med|low|off|0-255>"
			exit 1
			;;
	esac
}

cmd_pwm1() {
	CHIP=/sys/class/pwm/pwmchip0
	[ -d "$CHIP" ] || { echo "ERROR: $CHIP not found"; exit 1; }
	[ -d "$CHIP/pwm1" ] || echo 1 > "$CHIP/export" 2>/dev/null || true
	case "${1:-}" in
		on)
			PERIOD="${2:-100000}"
			DUTY="${3:-50000}"
			echo "$PERIOD" > "$CHIP/pwm1/period"
			echo "$DUTY" > "$CHIP/pwm1/duty_cycle"
			echo 1 > "$CHIP/pwm1/enable"
			echo "PWM1 (Pin 7) ON: period=${PERIOD}ns duty=${DUTY}ns"
			;;
		off)
			echo 0 > "$CHIP/pwm1/enable"
			echo "PWM1 (Pin 7) OFF"
			;;
		*)
			echo "Usage: $0 pwm1 <on [period_ns duty_ns]|off>"
			exit 1
			;;
	esac
}

cmd_led() {
	COLOR="${1:-}"
	MODE="${2:-}"
	LED_DIR=$(ls -d /sys/class/leds/*"${COLOR}"* 2>/dev/null | head -n 1 || true)
	[ -d "$LED_DIR" ] || { echo "ERROR: LED matching '$COLOR' not found"; exit 1; }
	case "$MODE" in
		on)        echo none > "$LED_DIR/trigger"; echo 255 > "$LED_DIR/brightness" ;;
		off)       echo none > "$LED_DIR/trigger"; echo 0 > "$LED_DIR/brightness" ;;
		heartbeat) echo heartbeat > "$LED_DIR/trigger" ;;
		*)         echo "Usage: $0 led <green|blue> <on|off|heartbeat>"; exit 1 ;;
	esac
	echo "LED $(basename "$LED_DIR") -> $MODE"
}

cmd_gpio() {
	case "${1:-}" in
		info) gpioinfo gpiochip0 ;;
		get)  gpioget gpiochip0 "${2:?Specify GPIO line number}" ;;
		set)  gpioset gpiochip0 "${2:?Specify GPIO line}"="${3:?Specify 0 or 1}" ;;
		*)    echo "Usage: $0 gpio <info | get <line> | set <line> <0|1>>"; exit 1 ;;
	esac
}

case "${1:-status}" in
	status) cmd_status ;;
	fan)    shift; cmd_fan "$@" ;;
	pwm1)   shift; cmd_pwm1 "$@" ;;
	led)    shift; cmd_led "$@" ;;
	gpio)   shift; cmd_gpio "$@" ;;
	*)
		echo "Usage: $0 <status | fan ... | pwm1 ... | led ... | gpio ...>"
		exit 1
		;;
esac
