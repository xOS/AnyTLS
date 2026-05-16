#!/usr/bin/env bash
PATH=/bin:/sbin:/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin:~/bin
export PATH

#=================================================
#	System Required: Linux (Debian/Ubuntu/CentOS/RHEL)
#	Description: AnyTLS-RS 安装管理脚本
#	Author: 春夏
#	Home: https://aapsl.com
#=================================================

sh_ver="0.1.1"
repo_owner="ssrlive"
repo_name="anytls-rs"
shell_url="https://raw.githubusercontent.com/xOS/AnyTLS/master/anytls.sh"

script_dir=$(cd "$(dirname "$0")"; pwd)
script_name=$(basename "$0")
install_dir="/etc/anytls"
bin_dir="/usr/local/bin"
service_name="anytls-server.service"
service_path="/etc/systemd/system/${service_name}"
config_file="${install_dir}/anytls.conf"
scheme_file="${install_dir}/scheme.txt"
ca_key="${install_dir}/ca.key"
ca_cert="${install_dir}/ca.crt"
server_key="${install_dir}/server.key"
server_key_rsa="${install_dir}/server_rsa.key"
server_cert="${install_dir}/server.crt"
server_csr="${install_dir}/server.csr"
server_ext="${install_dir}/server.ext"
server_bin="${bin_dir}/anytls-server"

release_asset_x86_64="anytls-x86_64-unknown-linux-musl.tar.gz"
release_asset_aarch64="anytls-aarch64-unknown-linux-gnu.tar.gz"

Green_font_prefix="\033[32m" && Red_font_prefix="\033[31m" && Green_background_prefix="\033[42;37m" && Red_background_prefix="\033[41;37m" && Font_color_suffix="\033[0m" && Yellow_font_prefix="\033[0;33m"
Info="${Green_font_prefix}[信息]${Font_color_suffix}"
Error="${Red_font_prefix}[错误]${Font_color_suffix}"
Tip="${Yellow_font_prefix}[注意]${Font_color_suffix}"

release=""
arch=""
status=""
hostip=""
anytls_listen=""
anytls_password=""
anytls_sni=""
anytls_skip_cert_verify="true"
anytls_log_level="info"
anytls_padding_scheme="${scheme_file}"

checkRoot(){
	[[ $EUID != 0 ]] && echo -e "${Error} 当前非ROOT账号(或没有ROOT权限)，无法继续操作，请更换ROOT账号或使用 ${Green_background_prefix}sudo su${Font_color_suffix} 命令获取临时ROOT权限。" && exit 1
}

checkSys(){
	if [[ -f /etc/redhat-release ]]; then
		release="centos"
	elif cat /etc/issue 2>/dev/null | grep -q -E -i "debian"; then
		release="debian"
	elif cat /etc/issue 2>/dev/null | grep -q -E -i "ubuntu"; then
		release="ubuntu"
	elif cat /etc/issue 2>/dev/null | grep -q -E -i "centos|red hat|redhat|rocky|alma"; then
		release="centos"
	elif cat /proc/version 2>/dev/null | grep -q -E -i "debian"; then
		release="debian"
	elif cat /proc/version 2>/dev/null | grep -q -E -i "ubuntu"; then
		release="ubuntu"
	elif cat /proc/version 2>/dev/null | grep -q -E -i "centos|red hat|redhat|rocky|alma"; then
		release="centos"
	elif [[ -f /etc/os-release ]]; then
		. /etc/os-release
		case "${ID:-}" in
			ubuntu) release="ubuntu" ;;
			debian) release="debian" ;;
			centos|rhel|rocky|almalinux|fedora) release="centos" ;;
		esac
	fi
	[[ -z "${release}" ]] && echo -e "${Error} 暂不支持当前系统，请使用 Debian/Ubuntu/CentOS/RHEL 系列 Linux。" && exit 1
}

checkDependencies(){
	local deps=("curl" "openssl" "tar")
	for cmd in "${deps[@]}"; do
		if ! command -v "$cmd" >/dev/null 2>&1; then
			echo -e "${Error} 缺少依赖: ${cmd}，正在尝试安装..."
			installDependencies
			return 0
		fi
	done
	echo -e "${Info} 依赖检查完成"
}

installDependencies(){
	if [[ ${release} == "centos" ]]; then
		if command -v dnf >/dev/null 2>&1; then
			dnf install -y curl openssl tar ca-certificates iproute
		else
			yum install -y curl openssl tar ca-certificates iproute
		fi
	else
		apt-get update
		apt-get install -y curl openssl tar ca-certificates iproute2
	fi
	echo -e "${Info} 依赖安装完成"
}

sysArch() {
	uname_arch=$(uname -m)
	if [[ "${uname_arch}" == "x86_64" ]] || [[ "${uname_arch}" == "amd64" ]]; then
		arch="amd64"
	elif [[ "${uname_arch}" == "aarch64" ]] || [[ "${uname_arch}" == "arm64" ]]; then
		arch="aarch64"
	else
		echo -e "${Error} 暂不支持当前架构：${uname_arch}"
		exit 1
	fi
}

checkInstalledStatus(){
	[[ ! -e ${server_bin} ]] && echo -e "${Error} AnyTLS Server 没有安装，请检查！" && exit 1
}

checkStatus(){
	if systemctl is-active "${service_name}" >/dev/null 2>&1; then
		status="running"
	else
		status="stopped"
	fi
}

generatePassword(){
	tr -dc A-Za-z0-9 </dev/urandom | head -c 16
}

detectPublicHost(){
	local hostaddr
	hostaddr=$(curl -4 -fsS --max-time 5 https://ip.sb 2>/dev/null || true)
	[[ -n "${hostaddr}" ]] && echo "${hostaddr}" && return 0
	hostaddr=$(curl -4 -fsS --max-time 5 https://api.ip.sb/ip 2>/dev/null || true)
	[[ -n "${hostaddr}" ]] && echo "${hostaddr}" && return 0
	hostaddr=$(curl -4 -fsS --max-time 5 https://ifconfig.me 2>/dev/null || true)
	[[ -n "${hostaddr}" ]] && echo "${hostaddr}" && return 0
	hostname -f 2>/dev/null || hostname
}

detectReleaseAsset(){
	sysArch
	if [[ "${arch}" == "amd64" ]]; then
		echo "${release_asset_x86_64}"
	else
		echo "${release_asset_aarch64}"
	fi
}

downloadRelease(){
	local asset_name=$1
	local release_url="https://github.com/${repo_owner}/${repo_name}/releases/latest/download/${asset_name}"
	local tmpdir
	local archive_path
	local found_bin

	tmpdir=$(mktemp -d)
	archive_path="${tmpdir}/${asset_name}"

	echo -e "${Info} 正在下载 AnyTLS release：${asset_name}"
	if ! curl -fL --connect-timeout 15 --max-time 300 "${release_url}" -o "${archive_path}"; then
		rm -rf "${tmpdir}"
		echo -e "${Error} 下载失败：${release_url}"
		return 1
	fi

	echo -e "${Info} 正在解压 release 包..."
	if ! tar -xzf "${archive_path}" -C "${tmpdir}"; then
		rm -rf "${tmpdir}"
		echo -e "${Error} release 包解压失败"
		return 1
	fi

	found_bin=$(find "${tmpdir}" -type f -name "anytls-server" | head -n 1)
	if [[ -z "${found_bin}" ]]; then
		rm -rf "${tmpdir}"
		echo -e "${Error} release 包中未找到 anytls-server 可执行文件"
		return 1
	fi

	install -m 0755 "${found_bin}" "${server_bin}"
	rm -rf "${tmpdir}"
	echo -e "${Info} AnyTLS Server 主程序下载安装完毕！"
	return 0
}

readConfig(){
	[[ ! -e ${config_file} ]] && echo -e "${Error} AnyTLS Server 配置文件不存在！" && exit 1
	# shellcheck disable=SC1090
	source "${config_file}"
	anytls_listen="${ANYTLS_LISTEN:-0.0.0.0:8443}"
	anytls_password="${ANYTLS_PASSWORD:-}"
	anytls_sni="${ANYTLS_SNI:-cn.bing.com}"
	anytls_skip_cert_verify="${ANYTLS_SKIP_CERT_VERIFY:-true}"
	anytls_log_level="${ANYTLS_LOG_LEVEL:-info}"
	anytls_padding_scheme="${ANYTLS_PADDING_SCHEME:-${scheme_file}}"
	hostip="${ANYTLS_PUBLIC_HOST:-}"
}

writeConfig(){
	mkdir -p "${install_dir}"
	chmod 700 "${install_dir}"
	if [[ -f "${config_file}" ]]; then
		cp "${config_file}" "${config_file}.bak.$(date +%Y%m%d_%H%M%S)"
		echo -e "${Info} 已备份旧配置文件到 ${config_file}.bak"
	fi
	cat > "${config_file}" << EOF
ANYTLS_LISTEN=$(printf '%q' "${anytls_listen}")
ANYTLS_PASSWORD=$(printf '%q' "${anytls_password}")
ANYTLS_SNI=$(printf '%q' "${anytls_sni}")
ANYTLS_SKIP_CERT_VERIFY=$(printf '%q' "${anytls_skip_cert_verify}")
ANYTLS_LOG_LEVEL=$(printf '%q' "${anytls_log_level}")
ANYTLS_PADDING_SCHEME=$(printf '%q' "${anytls_padding_scheme}")
ANYTLS_PUBLIC_HOST=$(printf '%q' "${hostip}")
EOF
	chmod 600 "${config_file}"
}

ensureSchemeFile(){
	local target_scheme="${anytls_padding_scheme:-${scheme_file}}"

	mkdir -p "${install_dir}"
	chmod 700 "${install_dir}"
	if [[ ! -f "${target_scheme}" ]]; then
		cat > "${target_scheme}" << EOF
stop=8
0=30-30
1=100-400
2=400-500,c,500-1000,c,500-1000,c,500-1000,c,500-1000
3=9-9,500-1000
4=500-1000
5=500-1000
6=500-1000
7=500-1000
EOF
		chmod 600 "${target_scheme}"
		echo -e "${Info} 已创建默认 Padding Scheme：${target_scheme}"
	fi
	anytls_padding_scheme="${target_scheme}"
}

generateCertificates(){
	local fake_domain=$1

	mkdir -p "${install_dir}"
	chmod 700 "${install_dir}"

	rm -f "${ca_key}" "${ca_cert}" "${server_key}" "${server_key_rsa}" "${server_cert}" "${server_csr}" "${server_ext}" "${install_dir}/ca.srl"

	echo -e "${Info} 正在为 ${fake_domain} 生成证书..."
	openssl genrsa -out "${ca_key}" 4096 >/dev/null 2>&1 || return 1
	openssl req -x509 -new -nodes -key "${ca_key}" -sha256 -days 3650 -subj "/CN=AnyTLS Local CA" -out "${ca_cert}" >/dev/null 2>&1 || return 1

	openssl genrsa -out "${server_key_rsa}" 2048 >/dev/null 2>&1 || return 1
	openssl pkcs8 -topk8 -nocrypt -in "${server_key_rsa}" -out "${server_key}" >/dev/null 2>&1 || return 1
	openssl req -new -key "${server_key}" -subj "/CN=${fake_domain}" -out "${server_csr}" >/dev/null 2>&1 || return 1

	cat > "${server_ext}" << EOF
[v3_req]
subjectAltName = @alt_names
basicConstraints = CA:FALSE
keyUsage = digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth

[alt_names]
DNS.1 = ${fake_domain}
EOF

	openssl x509 -req -in "${server_csr}" -CA "${ca_cert}" -CAkey "${ca_key}" -CAcreateserial -out "${server_cert}" -days 3650 -sha256 -extfile "${server_ext}" -extensions v3_req >/dev/null 2>&1 || return 1
	rm -f "${server_key_rsa}" "${install_dir}/ca.srl" "${server_csr}" "${server_ext}"
	chmod 600 "${ca_key}" "${server_key}"
	chmod 644 "${ca_cert}" "${server_cert}"
}

setupService(){
	local exec_start

	ensureSchemeFile
	exec_start="${server_bin} -l ${anytls_listen} -p ${anytls_password} --sni ${anytls_sni} --cert ${server_cert} --key ${server_key} --log ${anytls_log_level}"
	if [[ -n "${anytls_padding_scheme}" ]]; then
		exec_start="${exec_start} --padding-scheme ${anytls_padding_scheme}"
	fi

	cat > "${service_path}" << EOF
[Unit]
Description=AnyTLS Server
After=network.target

[Service]
Type=simple
User=root
Restart=on-failure
RestartSec=5s
ExecStart=${exec_start}

[Install]
WantedBy=multi-user.target
EOF
	systemctl daemon-reload
	systemctl enable anytls-server.service >/dev/null 2>&1
	echo -e "${Info} AnyTLS Server 服务配置完成！"
}

waitServiceRunning(){
	local action_name=$1
	local timeout=5
	local elapsed=0

	while [[ ${elapsed} -lt ${timeout} ]]; do
		sleep 1
		checkStatus
		if [[ "${status}" == "running" ]]; then
			echo -e "${Info} AnyTLS Server ${action_name}成功！"
			return 0
		fi
		((elapsed++))
	done

	checkStatus
	if [[ "${status}" == "running" ]]; then
		echo -e "${Info} AnyTLS Server ${action_name}成功！"
		return 0
	fi

	echo -e "${Error} AnyTLS Server ${action_name}失败！"
	echo -e "${Error} 请使用 'systemctl status anytls-server' 查看详细错误信息"
	journalctl -u anytls-server -n 20 --no-pager 2>/dev/null
	return 1
}

setSNI(){
	local default_sni="${anytls_sni:-cn.bing.com}"
	echo -e "${Tip} AnyTLS 的 SNI/伪装域名建议填写一个真实可访问的域名，例如 cn.bing.com。"
	read -e -p "(默认: ${default_sni}):" input_sni
	[[ -z "${input_sni}" ]] && input_sni="${default_sni}"
	while [[ "${input_sni}" =~ [[:space:]] ]]; do
		echo -e "${Error} SNI 不能包含空格，请重新输入。"
		read -e -p "(默认: ${default_sni}):" input_sni
		[[ -z "${input_sni}" ]] && input_sni="${default_sni}"
	done
	anytls_sni="${input_sni}"
	echo && echo "=============================="
	echo -e "SNI : ${Red_background_prefix} ${anytls_sni} ${Font_color_suffix}"
	echo "==============================" && echo
}

setPort(){
	local current_port="8443"
	if [[ -n "${anytls_listen}" ]]; then
		current_port="${anytls_listen##*:}"
	fi
	while true; do
		echo -e "${Tip} 本步骤不涉及系统防火墙端口操作，请手动放行相应端口！"
		echo -e "请输入 AnyTLS Server 端口${Yellow_font_prefix}[1-65535]${Font_color_suffix}"
		read -e -p "(默认: ${current_port}):" port_input
		[[ -z "${port_input}" ]] && port_input="${current_port}"
		if [[ ${port_input} =~ ^[0-9]+$ ]] && [[ ${port_input} -ge 1 && ${port_input} -le 65535 ]]; then
			if command -v ss >/dev/null 2>&1 && ss -tuln 2>/dev/null | grep -q ":${port_input} "; then
				echo -e "${Error} 端口 ${port_input} 已被占用，请选择其他端口。"
			else
				anytls_listen="0.0.0.0:${port_input}"
				echo && echo "=============================="
				echo -e "端口 : ${Red_background_prefix} ${port_input} ${Font_color_suffix}"
				echo "==============================" && echo
				break
			fi
		else
			echo -e "${Error} 输入错误，请输入正确的端口号。"
			sleep 2s
		fi
	done
}

setPassword(){
	local prompt_text="(默认: 随机生成):"
	local default_password=""

	if [[ -n "${anytls_password}" ]]; then
		prompt_text="(默认: 保留当前密码):"
		default_password="${anytls_password}"
	fi

	echo "请输入 AnyTLS Server 密码 [0-9][a-z][A-Z] "
	while true; do
		read -e -p "${prompt_text}" password_input
		if [[ -z "${password_input}" ]]; then
			if [[ -n "${default_password}" ]]; then
				password_input="${default_password}"
			else
				password_input=$(generatePassword)
			fi
		fi
		if [[ "${password_input}" =~ ^[A-Za-z0-9]+$ ]]; then
			anytls_password="${password_input}"
			break
		fi
		echo -e "${Error} 密码仅支持数字和大小写字母，请重新输入。"
	done

	echo && echo "=============================="
	echo -e "密码 : ${Red_background_prefix} ${anytls_password} ${Font_color_suffix}"
	echo "==============================" && echo
}

setSkipCertVerify(){
	local default_choice="1"
	if [[ "${anytls_skip_cert_verify}" == "false" ]]; then
		default_choice="2"
	fi
	echo -e "是否跳过证书验证？
==================================
${Green_font_prefix} 1.${Font_color_suffix} 是  ${Green_font_prefix} 2.${Font_color_suffix} 否
=================================="
	read -e -p "(默认：${default_choice})：" skip_verify
	[[ -z "${skip_verify}" ]] && skip_verify="${default_choice}"
	if [[ "${skip_verify}" == "2" ]]; then
		anytls_skip_cert_verify="false"
	else
		anytls_skip_cert_verify="true"
	fi
	echo && echo "=================================="
	echo -e "跳过证书验证：${Red_background_prefix} ${anytls_skip_cert_verify} ${Font_color_suffix}"
	echo "==================================" && echo
}

startAnyTLS(){
	checkInstalledStatus
	checkStatus
	if [[ "${status}" == "running" ]]; then
		echo -e "${Info} AnyTLS Server 已在运行！"
		return 0
	fi
	echo -e "${Info} 正在启动 AnyTLS Server..."
	systemctl start anytls-server.service
	waitServiceRunning "启动"
}

stopAnyTLS(){
	checkInstalledStatus
	checkStatus
	[[ ! "${status}" == "running" ]] && echo -e "${Error} AnyTLS Server 没有运行，请检查！" && sleep 2s && startMenu
	systemctl stop anytls-server.service
	echo -e "${Info} AnyTLS Server 停止成功！"
	sleep 2s
	startMenu
}

restartAnyTLS(){
	checkInstalledStatus
	echo -e "${Info} 正在重启 AnyTLS Server..."
	systemctl restart anytls-server.service
	waitServiceRunning "重启"
	sleep 2s
	startMenu
}

applyConfigAndRestart(){
	writeConfig
	setupService
	echo -e "${Info} 正在重启 AnyTLS Server..."
	systemctl restart anytls-server.service
	waitServiceRunning "重启"
}

viewStatus(){
	checkInstalledStatus
	systemctl status anytls-server.service
	echo
	read -e -p "按 Enter 继续..."
	startMenu
}

normalizeVersion(){
	echo "$1" | grep -oE 'v?[0-9]+(\.[0-9]+)+' | head -n 1
}

getLocalVersion(){
	[[ ! -e ${server_bin} ]] && echo "未安装" && return 1
	local raw_version
	raw_version=$("${server_bin}" --version 2>/dev/null || "${server_bin}" -v 2>/dev/null || echo "未知版本")
	normalizeVersion "${raw_version}"
}

getRemoteVersion(){
	local latest_release_url="https://api.github.com/repos/${repo_owner}/${repo_name}/releases/latest"
	curl -fsS --max-time 5 "${latest_release_url}" 2>/dev/null | grep -oP '"tag_name":\s*"\K[^"]+' || echo "获取失败"
}

compareVersions(){
	local version1 version2
	version1=$(echo "$1" | sed 's/^v//')
	version2=$(echo "$2" | sed 's/^v//')
	[[ "${version1}" == "${version2}" ]] && return 1
	if printf '%s\n' "${version1}" "${version2}" | sort -V | head -1 | grep -q "^${version1}$"; then
		return 2
	else
		return 0
	fi
}

installAnyTLS(){
	checkRoot
	[[ -e ${server_bin} ]] && echo -e "${Error} 检测到 AnyTLS Server 已安装，请先卸载旧版再安装新版!" && sleep 2s && startMenu
	echo -e "${Info} 开始设置 配置..."
	anytls_sni=""
	anytls_listen=""
	anytls_password=""
	anytls_skip_cert_verify="true"
	setSNI
	setPort
	setPassword
	setSkipCertVerify
	hostip=$(detectPublicHost)
	echo -e "${Info} 开始安装/配置 依赖..."
	checkDependencies
	installDependencies
	echo -e "${Info} 开始下载/安装..."
	asset_name=$(detectReleaseAsset)
	downloadRelease "${asset_name}" || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 开始生成 证书..."
	generateCertificates "${anytls_sni}" || { echo -e "${Error} 证书生成失败"; sleep 2s; startMenu; return 1; }
	echo -e "${Info} 开始安装 服务脚本..."
	setupService
	echo -e "${Info} 开始写入 配置文件..."
	writeConfig
	echo -e "${Info} 所有步骤 安装完毕，开始启动..."
	startAnyTLS || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 启动完成，查看配置..."
	viewConfig
}

updateAnyTLS(){
	checkInstalledStatus
	checkDependencies
	readConfig

	echo -e "${Info} 正在检测版本..."
	local local_version remote_version
	local_version=$(getLocalVersion)
	remote_version=$(getRemoteVersion)

	[[ -z "${local_version}" ]] && local_version="未知版本"
	echo -e "${Info} 本地版本：${local_version}"
	echo -e "${Info} 最新版本：${remote_version}"

	if [[ "${remote_version}" == "获取失败" ]]; then
		echo -e "${Error} 获取远程版本失败，请稍后重试。"
		sleep 2s
		startMenu
		return 1
	fi

	compareVersions "${local_version}" "${remote_version}"
	if [[ $? -eq 1 ]]; then
		echo -e "${Tip} 已是最新版本，无需更新。"
		sleep 2s
		startMenu
		return 0
	fi

	echo "确定要更新 AnyTLS Server ? (y/N)"
	read -e -p "(默认: n):" confirm
	[[ -z "${confirm}" ]] && confirm="n"
	if [[ ${confirm} != [Yy] ]]; then
		echo -e "${Info} 已取消更新"
		sleep 2s
		startMenu
		return 0
	fi

	local backup_bin="${server_bin}.backup.$(date +%Y%m%d_%H%M%S)"
	cp "${server_bin}" "${backup_bin}"

	echo -e "${Info} 开始更新 AnyTLS Server..."
	systemctl stop anytls-server.service >/dev/null 2>&1 || true
	asset_name=$(detectReleaseAsset)
	if downloadRelease "${asset_name}"; then
		systemctl daemon-reload
		startAnyTLS
		if [[ $? -eq 0 ]]; then
			echo -e "${Info} AnyTLS Server 更新完成（${local_version} -> ${remote_version}）。"
			sleep 2s
			startMenu
			return 0
		fi
	fi

	echo -e "${Error} 更新失败，开始回滚旧版本..."
	cp "${backup_bin}" "${server_bin}"
	systemctl start anytls-server.service >/dev/null 2>&1 || true
	echo -e "${Tip} 已回滚到旧版本：${backup_bin}"
	sleep 2s
	startMenu
}

modifySNI(){
	checkInstalledStatus
	readConfig
	setSNI
	hostip=$(detectPublicHost)
	generateCertificates "${anytls_sni}" || { echo -e "${Error} 证书生成失败"; sleep 2s; startMenu; return 1; }
	applyConfigAndRestart || return 1
	echo -e "${Info} SNI 修改完成。"
	sleep 2s
	startMenu
}

modifyPort(){
	checkInstalledStatus
	readConfig
	setPort
	hostip=$(detectPublicHost)
	applyConfigAndRestart || return 1
	echo -e "${Info} 端口修改完成。"
	sleep 2s
	startMenu
}

modifyPassword(){
	checkInstalledStatus
	readConfig
	anytls_password=""
	setPassword
	hostip=$(detectPublicHost)
	applyConfigAndRestart || return 1
	echo -e "${Info} 密码修改完成。"
	sleep 2s
	startMenu
}

modifySkipCertVerify(){
	checkInstalledStatus
	readConfig
	setSkipCertVerify
	writeConfig
	echo -e "${Info} 跳过证书验证选项修改完成。"
	sleep 2s
	startMenu
}

reconfigureAnyTLS(){
	checkInstalledStatus
	readConfig
	echo -e "${Info} 开始重新配置 AnyTLS Server..."
	setSNI
	setPort
	setPassword
	setSkipCertVerify
	hostip=$(detectPublicHost)
	generateCertificates "${anytls_sni}" || { echo -e "${Error} 证书生成失败"; sleep 2s; startMenu; return 1; }
	applyConfigAndRestart || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 重新配置完成。"
	sleep 2s
	viewConfig
}

setConfig(){
	checkInstalledStatus
	echo && echo -e "请输入要操作配置项的序号，然后回车
==============================
 ${Green_font_prefix}1.${Font_color_suffix} 修改 SNI
 ${Green_font_prefix}2.${Font_color_suffix} 修改 端口
 ${Green_font_prefix}3.${Font_color_suffix} 修改 密码
 ${Green_font_prefix}4.${Font_color_suffix} 开关 跳过证书验证" && echo
	read -e -p "(默认: 取消):" modify
	[[ -z "${modify}" ]] && echo "已取消..." && sleep 2s && startMenu
	if [[ "${modify}" == "1" ]]; then
		modifySNI
	elif [[ "${modify}" == "2" ]]; then
		modifyPort
	elif [[ "${modify}" == "3" ]]; then
		modifyPassword
	elif [[ "${modify}" == "4" ]]; then
		modifySkipCertVerify
	else
		echo -e "${Error} 请输入正确数字${Yellow_font_prefix}[1-4]${Font_color_suffix}"
		sleep 2s
		setConfig
	fi
}

viewConfig(){
	checkInstalledStatus
	readConfig
	local public_host="${hostip:-$(detectPublicHost)}"
	local listen_port="${anytls_listen##*:}"
	local node_name="${HOSTNAME:-$(hostname)}"
	local allow_insecure="0"
	local protocol_link=""

	if [[ "${anytls_skip_cert_verify}" == "true" ]]; then
		allow_insecure="1"
	fi
	if [[ -n "${anytls_password}" ]]; then
		protocol_link="anytls://${anytls_password}@${public_host}:${listen_port}/?sni=${anytls_sni}&allowInsecure=${allow_insecure}#${node_name}"
	else
		protocol_link="anytls://${public_host}:${listen_port}/?sni=${anytls_sni}&allowInsecure=${allow_insecure}#${node_name}"
	fi

	clear && echo
	echo -e "AnyTLS Server 配置信息："
	echo -e "—————————————————————————"
	echo -e " 服务地址\t: ${Green_font_prefix}${public_host}${Font_color_suffix}"
	echo -e " 端口\t\t: ${Green_font_prefix}${listen_port}${Font_color_suffix}"
	echo -e " 密码\t\t: ${Green_font_prefix}${anytls_password:-未记录}${Font_color_suffix}"
	echo -e " SNI\t\t: ${Green_font_prefix}${anytls_sni:-cn.bing.com}${Font_color_suffix}"
	echo -e " 跳过证书验证\t: ${Green_font_prefix}${anytls_skip_cert_verify}${Font_color_suffix}"
	echo -e " Scheme 路径\t: ${Green_font_prefix}${anytls_padding_scheme}${Font_color_suffix}"
	echo -e " 证书路径\t: ${Green_font_prefix}${ca_cert}${Font_color_suffix}"
	echo -e " 配置文件\t: ${Green_font_prefix}${config_file}${Font_color_suffix}"
	echo -e "—————————————————————————"
	echo -e "${Info} 协议链接："
	echo -e "${protocol_link}\n"
	echo -e "${Info} Surge 配置："
	echo -e "${node_name} = anytls, ${public_host}, ${listen_port}, password=${anytls_password}, skip-cert-verify=${anytls_skip_cert_verify}, sni=${anytls_sni}"
	if [[ "${anytls_skip_cert_verify}" == "false" ]]; then
		echo -e "${Tip} 当前未跳过证书验证，请在客户端导入 Root CA：${ca_cert}"
	fi
	echo -e "—————————————————————————"
	read -e -p "按 Enter 继续..."
	startMenu
}

uninstallAnyTLS(){
	checkRoot
	if [[ ! -e ${server_bin} && ! -e ${service_path} && ! -e ${install_dir} ]]; then
		echo -e "${Tip} 当前未检测到 AnyTLS 安装。"
		sleep 2s
		startMenu
		return 0
	fi

	echo "确定要卸载 AnyTLS Server ? (y/N)"
	read -e -p "(默认: n):" confirm
	[[ -z "${confirm}" ]] && confirm="n"
	if [[ ${confirm} == [Yy] ]]; then
		systemctl stop anytls-server.service >/dev/null 2>&1 || true
		systemctl disable anytls-server.service >/dev/null 2>&1 || true
		rm -f "${service_path}"
		systemctl daemon-reload >/dev/null 2>&1 || true
		rm -f "${server_bin}"
		rm -rf "${install_dir}"
		echo -e "${Info} AnyTLS Server 卸载完成！"
	else
		echo -e "${Info} 卸载已取消..."
	fi
	sleep 2s
	startMenu
}

updateShell(){
	local sh_new_ver
	local script_path="${script_dir}/${script_name}"
	local tmp_script

	checkDependencies
	echo -e "当前版本为 [ ${sh_ver} ]，开始检测最新版本..."
	sh_new_ver=$(curl -fsSL --max-time 15 "${shell_url}" 2>/dev/null | grep 'sh_ver="' | awk -F "=" '{print $NF}' | sed 's/\"//g' | head -1)
	[[ -z ${sh_new_ver} ]] && echo -e "${Error} 检测最新版本失败！" && sleep 2s && startMenu
	if [[ ${sh_new_ver} != ${sh_ver} ]]; then
		echo -e "发现新版本[ ${sh_new_ver} ]，是否更新？[Y/n]"
		read -p "(默认: y):" yn
		[[ -z "${yn}" ]] && yn="y"
		if [[ ${yn} == [Yy] ]]; then
			tmp_script=$(mktemp)
			if curl -fsSL --max-time 60 "${shell_url}" -o "${tmp_script}"; then
				mv "${tmp_script}" "${script_path}" && chmod +x "${script_path}"
				echo -e "脚本已更新为最新版本[ ${sh_new_ver} ]！"
				echo -e "3s后执行新脚本"
				sleep 3s
				exec bash "${script_path}"
			else
				rm -f "${tmp_script}"
				echo -e "${Error} 脚本下载失败！"
				sleep 2s
				startMenu
			fi
		else
			echo && echo "	已取消..." && echo
			sleep 2s
			startMenu
		fi
	else
		echo -e "当前已是最新版本[ ${sh_new_ver} ]！"
		sleep 2s
		startMenu
	fi
}

startMenu(){
	clear
	checkRoot
	checkSys
	sysArch

	echo && echo -e "
==============================
AnyTLS Server 管理脚本 ${Red_font_prefix}[v${sh_ver}]${Font_color_suffix}
==============================
 ${Green_font_prefix} 0.${Font_color_suffix} 检查脚本版本
——————————————————————————————
 ${Green_font_prefix} 1.${Font_color_suffix} 安装 AnyTLS Server
 ${Green_font_prefix} 2.${Font_color_suffix} 卸载 AnyTLS Server
 ${Green_font_prefix} 3.${Font_color_suffix} 更新 AnyTLS Server
——————————————————————————————
 ${Green_font_prefix} 4.${Font_color_suffix} 启动 AnyTLS Server
 ${Green_font_prefix} 5.${Font_color_suffix} 停止 AnyTLS Server
 ${Green_font_prefix} 6.${Font_color_suffix} 重启 AnyTLS Server
——————————————————————————————
 ${Green_font_prefix} 7.${Font_color_suffix} 修改 配置信息
 ${Green_font_prefix} 8.${Font_color_suffix} 查看 配置信息
 ${Green_font_prefix} 9.${Font_color_suffix} 查看 运行状态
——————————————————————————————
 ${Green_font_prefix}00.${Font_color_suffix} 退出脚本"

	echo "==============================" && echo
	if [[ -e ${server_bin} ]]; then
		if [[ -e ${config_file} ]]; then
			readConfig
		fi
		checkStatus
		if [[ "${status}" == "running" ]]; then
			echo -e " 当前状态: ${Green_font_prefix}已安装${Font_color_suffix}并${Green_font_prefix}已启动${Font_color_suffix}"
		else
			echo -e " 当前状态: ${Green_font_prefix}已安装${Font_color_suffix}但${Red_font_prefix}未启动${Font_color_suffix}"
		fi
	else
		echo -e " 当前状态: ${Red_font_prefix}未安装${Font_color_suffix}"
	fi
	echo

	read -e -p " 请输入数字[0-9/00]:" num
	case "$num" in
		0)
		updateShell
		;;
		1)
		installAnyTLS
		;;
		2)
		uninstallAnyTLS
		;;
		3)
		updateAnyTLS
		;;
		4)
		startAnyTLS
		sleep 2s
		startMenu
		;;
		5)
		stopAnyTLS
		;;
		6)
		restartAnyTLS
		;;
		7)
		setConfig
		;;
		8)
		viewConfig
		;;
		9)
		viewStatus
		;;
		00)
		exit 1
		;;
		*)
		echo -e "请输入正确数字${Yellow_font_prefix}[0-9/00]${Font_color_suffix}"
		sleep 2s
		startMenu
		;;
	esac
}

startMenu
