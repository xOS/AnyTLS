#!/usr/bin/env bash
PATH=/bin:/sbin:/usr/bin:/usr/sbin:/usr/local/bin:/usr/local/sbin:~/bin
export PATH

#=================================================
#	System Required: Linux (Debian/Ubuntu/CentOS/RHEL)
#	Description: AnyTLS-Go 安装管理脚本
#	Author: 春夏
#	Home: https://aapls.com
#=================================================

sh_ver="0.2.0"
repo_owner="anytls"
repo_name="anytls-go"
shell_url="https://raw.githubusercontent.com/xOS/AnyTLS/master/anytls.sh"

script_dir=$(cd "$(dirname "$0")"; pwd)
script_name=$(basename "$0")
install_dir="/etc/anytls"
bin_dir="/usr/local/bin"
service_name="anytls-server.service"
service_path="/etc/systemd/system/${service_name}"
config_file="${install_dir}/anytls.conf"
scheme_file="${install_dir}/scheme.txt"
version_file="${install_dir}/version"
server_bin="${bin_dir}/anytls-server"
client_bin="${bin_dir}/anytls-client"
default_client_sni="iosapps.itunes.apple.com"

Green_font_prefix="\033[32m" && Red_font_prefix="\033[31m" && Green_background_prefix="\033[42;37m" && Red_background_prefix="\033[41;37m" && Font_color_suffix="\033[0m" && Yellow_font_prefix="\033[0;33m"
Info="${Green_font_prefix}[信息]${Font_color_suffix}"
Error="${Red_font_prefix}[警告]${Font_color_suffix}"
Tip="${Yellow_font_prefix}[提示]${Font_color_suffix}"

release=""
arch=""
status=""
hostip=""
anytls_listen=""
anytls_password=""
anytls_log_level="warn"
anytls_padding_scheme="${scheme_file}"
anytls_client_sni="${default_client_sni}"
anytls_version=""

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
	local deps=("curl" "unzip")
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
			dnf install -y curl unzip ca-certificates iproute
		else
			yum install -y curl unzip ca-certificates iproute
		fi
	else
		apt-get update
		apt-get install -y curl unzip ca-certificates iproute2
	fi
	echo -e "${Info} 依赖安装完成"
}

sysArch() {
	local uname_arch
	uname_arch=$(uname -m)
	if [[ "${uname_arch}" == "x86_64" ]] || [[ "${uname_arch}" == "amd64" ]]; then
		arch="amd64"
	elif [[ "${uname_arch}" == "aarch64" ]] || [[ "${uname_arch}" == "arm64" ]]; then
		arch="arm64"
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

releaseVersionFromTag(){
	local remote_tag=$1
	echo "${remote_tag#v}"
}

detectReleaseAsset(){
	local remote_tag=$1
	local release_version
	sysArch
	release_version=$(releaseVersionFromTag "${remote_tag}")
	echo "anytls_${release_version}_linux_${arch}.zip"
}

getRemoteVersion(){
	local latest_release_url="https://api.github.com/repos/${repo_owner}/${repo_name}/releases/latest"
	local response
	local remote_tag

	response=$(curl -fsS --max-time 15 "${latest_release_url}" 2>/dev/null || true)
	remote_tag=$(printf '%s\n' "${response}" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
	[[ -n "${remote_tag}" ]] && echo "${remote_tag}" || echo "获取失败"
}

downloadRelease(){
	local remote_tag=$1
	local asset_name
	local release_url
	local tmpdir
	local archive_path
	local found_server
	local found_client

	if [[ -z "${remote_tag}" ]] || [[ "${remote_tag}" == "获取失败" ]]; then
		remote_tag=$(getRemoteVersion)
	fi
	if [[ "${remote_tag}" == "获取失败" ]]; then
		echo -e "${Error} 获取 AnyTLS-Go 最新版本失败"
		return 1
	fi

	asset_name=$(detectReleaseAsset "${remote_tag}")
	release_url="https://github.com/${repo_owner}/${repo_name}/releases/download/${remote_tag}/${asset_name}"
	tmpdir=$(mktemp -d)
	archive_path="${tmpdir}/${asset_name}"

	echo -e "${Info} 正在下载 AnyTLS-Go release：${asset_name}"
	if ! curl -fL --connect-timeout 15 --max-time 300 "${release_url}" -o "${archive_path}"; then
		rm -rf "${tmpdir}"
		echo -e "${Error} 下载失败：${release_url}"
		return 1
	fi

	echo -e "${Info} 正在解压 release 包..."
	if ! unzip -oq "${archive_path}" -d "${tmpdir}"; then
		rm -rf "${tmpdir}"
		echo -e "${Error} release 包解压失败"
		return 1
	fi

	found_server=$(find "${tmpdir}" -type f -name "anytls-server" | head -n 1)
	found_client=$(find "${tmpdir}" -type f -name "anytls-client" | head -n 1)
	if [[ -z "${found_server}" ]]; then
		rm -rf "${tmpdir}"
		echo -e "${Error} release 包中未找到 anytls-server 可执行文件"
		return 1
	fi

	install -m 0755 "${found_server}" "${server_bin}"
	if [[ -n "${found_client}" ]]; then
		install -m 0755 "${found_client}" "${client_bin}"
	fi
	rm -rf "${tmpdir}"
	anytls_version="${remote_tag}"
	echo -e "${Info} AnyTLS-Go 主程序下载安装完毕！"
	return 0
}

readConfig(){
	[[ ! -e ${config_file} ]] && echo -e "${Error} AnyTLS Server 配置文件不存在！" && exit 1
	# shellcheck disable=SC1090
	source "${config_file}"
	anytls_listen="${ANYTLS_LISTEN:-0.0.0.0:8443}"
	anytls_password="${ANYTLS_PASSWORD:-}"
	anytls_log_level="warn"
	anytls_padding_scheme="${scheme_file}"
	if [[ ${ANYTLS_CLIENT_SNI+x} ]]; then
		anytls_client_sni="${ANYTLS_CLIENT_SNI}"
	elif [[ ${ANYTLS_SNI+x} ]]; then
		anytls_client_sni="${ANYTLS_SNI}"
	else
		anytls_client_sni="${default_client_sni}"
	fi
	anytls_version="${ANYTLS_VERSION:-}"
	if [[ -z "${anytls_version}" && -f "${version_file}" ]]; then
		anytls_version=$(cat "${version_file}" 2>/dev/null || true)
	fi
}

writeVersionFile(){
	[[ -z "${anytls_version}" || "${anytls_version}" == "未知版本" ]] && return 0
	mkdir -p "${install_dir}"
	printf '%s\n' "${anytls_version}" > "${version_file}"
	chmod 644 "${version_file}"
}

writeConfig(){
	local backup_file

	mkdir -p "${install_dir}"
	chmod 700 "${install_dir}"
	if [[ -f "${config_file}" ]]; then
		backup_file="${config_file}.bak.$(date +%Y%m%d_%H%M%S)"
		cp "${config_file}" "${backup_file}"
		echo -e "${Info} 已备份旧配置文件到 ${backup_file}"
	fi
	cat > "${config_file}" << EOF
ANYTLS_LISTEN=$(printf '%q' "${anytls_listen}")
ANYTLS_PASSWORD=$(printf '%q' "${anytls_password}")
ANYTLS_CLIENT_SNI=$(printf '%q' "${anytls_client_sni}")
ANYTLS_VERSION=$(printf '%q' "${anytls_version}")
EOF
	chmod 600 "${config_file}"
	writeVersionFile
}

writeDefaultSchemeFile(){
	local target_scheme=$1

	mkdir -p "$(dirname "${target_scheme}")"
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
}

ensureSchemeFile(){
	local target_scheme="${scheme_file}"

	mkdir -p "${install_dir}"
	chmod 700 "${install_dir}"
	if [[ ! -f "${target_scheme}" ]]; then
		writeDefaultSchemeFile "${target_scheme}"
		echo -e "${Info} 已创建默认 Padding Scheme：${target_scheme}"
	fi
	anytls_padding_scheme="${target_scheme}"
}

setupService(){
	local exec_start

	ensureSchemeFile || return 1
	exec_start="${server_bin} -l ${anytls_listen} -p ${anytls_password}"
	exec_start="${exec_start} --padding-scheme ${scheme_file}"

	cat > "${service_path}" << EOF
[Unit]
Description=AnyTLS-Go Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=root
Environment=LOG_LEVEL=${anytls_log_level}
Restart=on-failure
RestartSec=5s
ExecStart=${exec_start}
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
	systemctl daemon-reload
	systemctl enable "${service_name}" >/dev/null 2>&1
	echo -e "${Info} AnyTLS-Go Server 服务配置完成！"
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
	echo -e "${Error} 请使用 'systemctl status ${service_name}' 查看详细错误信息"
	journalctl -u "${service_name}" -n 20 --no-pager 2>/dev/null
	return 1
}

setPort(){
	local current_port="8443"
	local port_input

	if [[ -n "${anytls_listen}" ]]; then
		current_port="${anytls_listen##*:}"
	fi
	while true; do
		echo -e "${Tip} 本步骤不涉及系统防火墙端口操作，请手动放行相应端口！"
		echo -e "请输入 AnyTLS Server 端口${Yellow_font_prefix}[1-65535]${Font_color_suffix}"
		read -e -p "(默认: ${current_port}):" port_input
		[[ -z "${port_input}" ]] && port_input="${current_port}"
		if [[ ${port_input} =~ ^[0-9]+$ ]] && [[ ${port_input} -ge 1 && ${port_input} -le 65535 ]]; then
			if command -v ss >/dev/null 2>&1 && [[ "${port_input}" != "${current_port}" ]] && ss -tuln 2>/dev/null | grep -q ":${port_input} "; then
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
	local password_input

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

setClientSNI(){
	local default_sni="${anytls_client_sni}"
	local input_sni

	echo -e "${Tip} 客户端 SNI 仅用于生成 URI/客户端配置，不会写入 anytls-go 服务端启动参数。"
	echo -e "${Tip} 留空表示不发送 SNI；如客户端需要伪装域名，可填写真实可访问域名。"
	echo -e "${Tip} 已设置 SNI 时，可输入 none 清空。"
	while true; do
		read -e -p "(默认: ${default_sni:-留空}):" input_sni
		[[ -z "${input_sni}" ]] && input_sni="${default_sni}"
		[[ "${input_sni}" == "none" ]] && input_sni=""
		if [[ "${input_sni}" =~ [[:space:]] ]]; then
			echo -e "${Error} SNI 不能包含空格，请重新输入。"
			continue
		fi
		anytls_client_sni="${input_sni}"
		echo && echo "=============================="
		echo -e "客户端 SNI : ${Red_background_prefix} ${anytls_client_sni:-不发送} ${Font_color_suffix}"
		echo "==============================" && echo
		break
	done
}

startAnyTLS(){
	checkInstalledStatus
	checkStatus
	if [[ "${status}" == "running" ]]; then
		echo -e "${Info} AnyTLS Server 已在运行！"
		return 0
	fi
	echo -e "${Info} 正在启动 AnyTLS Server..."
	systemctl start "${service_name}"
	waitServiceRunning "启动"
}

stopAnyTLS(){
	checkInstalledStatus
	checkStatus
	[[ ! "${status}" == "running" ]] && echo -e "${Error} AnyTLS Server 没有运行，请检查！" && sleep 2s && startMenu
	systemctl stop "${service_name}"
	echo -e "${Info} AnyTLS Server 停止成功！"
	sleep 2s
	startMenu
}

restartAnyTLS(){
	checkInstalledStatus
	echo -e "${Info} 正在重启 AnyTLS Server..."
	systemctl restart "${service_name}"
	waitServiceRunning "重启"
	sleep 2s
	startMenu
}

applyConfigAndRestart(){
	writeConfig
	setupService || return 1
	echo -e "${Info} 正在重启 AnyTLS Server..."
	systemctl restart "${service_name}"
	waitServiceRunning "重启"
}

viewStatus(){
	checkInstalledStatus
	systemctl status "${service_name}"
	echo
	read -e -p "按 Enter 继续..."
	startMenu
}

getLocalVersion(){
	[[ ! -e ${server_bin} ]] && echo "未安装" && return 1
	if [[ -f "${version_file}" ]]; then
		cat "${version_file}"
		return 0
	fi
	if [[ -f "${config_file}" ]]; then
		# shellcheck disable=SC1090
		source "${config_file}"
		[[ -n "${ANYTLS_VERSION:-}" ]] && echo "${ANYTLS_VERSION}" && return 0
	fi
	echo "未知版本"
	return 1
}

compareVersions(){
	local version1 version2
	version1=$(echo "$1" | sed 's/^v//')
	version2=$(echo "$2" | sed 's/^v//')
	if [[ -z "${version1}" || "${version1}" == "未知版本" ]]; then
		return 2
	fi
	[[ "${version1}" == "${version2}" ]] && return 1
	if printf '%s\n' "${version1}" "${version2}" | sort -V | head -1 | grep -q "^${version1}$"; then
		return 2
	else
		return 0
	fi
}

installAnyTLS(){
	local remote_version

	checkRoot
	[[ -e ${server_bin} ]] && echo -e "${Error} 检测到 AnyTLS Server 已安装，请先卸载旧版再安装新版!" && sleep 2s && startMenu
	echo -e "${Info} 开始设置 配置..."
	anytls_listen=""
	anytls_password=""
	anytls_log_level="warn"
	anytls_padding_scheme="${scheme_file}"
	anytls_client_sni="${default_client_sni}"
	anytls_version=""
	setPort
	setPassword
	setClientSNI
	hostip=$(detectPublicHost)
	echo -e "${Info} 开始安装/配置 依赖..."
	checkDependencies
	echo -e "${Info} 开始下载/安装..."
	remote_version=$(getRemoteVersion)
	if [[ "${remote_version}" == "获取失败" ]]; then
		echo -e "${Error} 获取远程版本失败，请稍后重试。"
		sleep 2s
		startMenu
		return 1
	fi
	downloadRelease "${remote_version}" || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 开始写入 配置文件..."
	writeConfig
	echo -e "${Info} 开始安装 服务脚本..."
	setupService || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 所有步骤 安装完毕，开始启动..."
	startAnyTLS || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 启动完成，查看配置..."
	viewConfig
}

updateAnyTLS(){
	local local_version
	local remote_version
	local backup_dir

	checkInstalledStatus
	checkDependencies
	readConfig

	echo -e "${Info} 正在检测版本..."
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

	backup_dir="${install_dir}/backup.$(date +%Y%m%d_%H%M%S)"
	mkdir -p "${backup_dir}"
	cp -p "${server_bin}" "${backup_dir}/anytls-server"
	[[ -e "${client_bin}" ]] && cp -p "${client_bin}" "${backup_dir}/anytls-client"

	echo -e "${Info} 开始更新 AnyTLS Server..."
	systemctl stop "${service_name}" >/dev/null 2>&1 || true
	if downloadRelease "${remote_version}" && setupService; then
		if startAnyTLS; then
			writeConfig
			rm -rf "${backup_dir}"
			echo -e "${Info} AnyTLS Server 更新完成（${local_version} -> ${remote_version}）。"
			sleep 2s
			startMenu
			return 0
		fi
	fi

	echo -e "${Error} 更新失败，开始回滚旧版本..."
	cp -p "${backup_dir}/anytls-server" "${server_bin}"
	if [[ -e "${backup_dir}/anytls-client" ]]; then
		cp -p "${backup_dir}/anytls-client" "${client_bin}"
	fi
	anytls_version="${local_version}"
	writeVersionFile
	systemctl start "${service_name}" >/dev/null 2>&1 || true
	echo -e "${Tip} 已回滚到旧版本：${local_version}"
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

modifyClientSNI(){
	checkInstalledStatus
	readConfig
	setClientSNI
	writeConfig
	echo -e "${Info} 客户端 SNI 修改完成。"
	sleep 2s
	startMenu
}

reconfigureAnyTLS(){
	checkInstalledStatus
	readConfig
	echo -e "${Info} 开始重新配置 AnyTLS Server..."
	setPort
	setPassword
	setClientSNI
	hostip=$(detectPublicHost)
	applyConfigAndRestart || { sleep 2s; startMenu; return 1; }
	echo -e "${Info} 重新配置完成。"
	sleep 2s
	viewConfig
}

setConfig(){
	checkInstalledStatus
	echo && echo -e "请输入要操作配置项的序号，然后回车
==============================
 ${Green_font_prefix}1.${Font_color_suffix} 修改 端口
 ${Green_font_prefix}2.${Font_color_suffix} 修改 密码
 ${Green_font_prefix}3.${Font_color_suffix} 修改 SNI
 ${Green_font_prefix}4.${Font_color_suffix} 重新配置 全部" && echo
	read -e -p "(默认: 取消):" modify
	[[ -z "${modify}" ]] && echo "已取消..." && sleep 2s && startMenu
	if [[ "${modify}" == "1" ]]; then
		modifyPort
	elif [[ "${modify}" == "2" ]]; then
		modifyPassword
	elif [[ "${modify}" == "3" ]]; then
		modifyClientSNI
	elif [[ "${modify}" == "4" ]]; then
		reconfigureAnyTLS
	else
		echo -e "${Error} 请输入正确数字${Yellow_font_prefix}[1-4]${Font_color_suffix}"
		sleep 2s
		setConfig
	fi
}

viewConfig(){
	checkInstalledStatus
	readConfig
	local public_host
	local listen_port
	local node_name
	local query_params="insecure=1"
	local protocol_link
	local surge_config

	public_host="$(detectPublicHost)"
	listen_port="${anytls_listen##*:}"
	node_name="${HOSTNAME:-$(hostname)}"

	if [[ -n "${anytls_client_sni}" ]]; then
		query_params="sni=${anytls_client_sni}&${query_params}"
	fi
	if [[ -n "${anytls_password}" ]]; then
		protocol_link="anytls://${anytls_password}@${public_host}:${listen_port}/?${query_params}#${node_name}"
	else
		protocol_link="anytls://${public_host}:${listen_port}/?${query_params}#${node_name}"
	fi

	surge_config="${node_name} = anytls, ${public_host}, ${listen_port}, password=${anytls_password}, skip-cert-verify=true"
	if [[ -n "${anytls_client_sni}" ]]; then
		surge_config="${surge_config}, sni=${anytls_client_sni}"
	fi

	clear && echo
	echo -e "AnyTLS-Go 配置信息："
	echo -e "—————————————————————————"
	echo -e " 服务地址\t: ${Green_font_prefix}${public_host}${Font_color_suffix}"
	echo -e " 端口\t\t: ${Green_font_prefix}${listen_port}${Font_color_suffix}"
	echo -e " 密码\t\t: ${Green_font_prefix}${anytls_password:-未记录}${Font_color_suffix}"
	echo -e " 版本\t\t: ${Green_font_prefix}${anytls_version:-未知版本}${Font_color_suffix}"
	echo -e " 日志等级\t: ${Green_font_prefix}${anytls_log_level}${Font_color_suffix}"
	echo -e " 客户端 SNI\t: ${Green_font_prefix}${anytls_client_sni:-不发送}${Font_color_suffix}"
	echo -e " TLS 校验\t: ${Green_font_prefix}insecure=1${Font_color_suffix}"
	echo -e " Scheme 路径\t: ${Green_font_prefix}${anytls_padding_scheme}${Font_color_suffix}"
	echo -e " 配置文件\t: ${Green_font_prefix}${config_file}${Font_color_suffix}"
	echo -e "—————————————————————————"
	echo -e "${Info} 协议链接："
	echo -e "${protocol_link}\n"
	echo -e "${Info} Surge 配置："
	echo -e "${surge_config}"
	echo -e "—————————————————————————"
	read -e -p "按 Enter 继续..."
	startMenu
}

uninstallAnyTLS(){
	checkRoot
	if [[ ! -e ${server_bin} && ! -e ${client_bin} && ! -e ${service_path} && ! -e ${install_dir} ]]; then
		echo -e "${Tip} 当前未检测到 AnyTLS 安装。"
		sleep 2s
		startMenu
		return 0
	fi

	echo "确定要卸载 AnyTLS Server ? (y/N)"
	read -e -p "(默认: n):" confirm
	[[ -z "${confirm}" ]] && confirm="n"
	if [[ ${confirm} == [Yy] ]]; then
		systemctl stop "${service_name}" >/dev/null 2>&1 || true
		systemctl disable "${service_name}" >/dev/null 2>&1 || true
		rm -f "${service_path}"
		systemctl daemon-reload >/dev/null 2>&1 || true
		rm -f "${server_bin}" "${client_bin}"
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
		read -p "(默认: y):" confirm
		[[ -z "${confirm}" ]] && confirm="y"
		if [[ ${confirm} == [Yy] ]]; then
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
AnyTLS-Go 管理脚本 ${Red_font_prefix}[v${sh_ver}]${Font_color_suffix}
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
