#!/bin/sh

set -e

ovpn_network=${OVPN_NETWORK:-172.21.0.0}
ovpn_netmask=${OVPN_NETMASK:-255.255.0.0}
cn=${OVPN_CN:-nethsec}
ovpn_port=${OVPN_UDP_PORT:-1194}
tun=${OVPN_TUN:-tunsec}
tun_mtu=${OVPN_TUN_MTU:-1500}
mssfix=${OVPN_MSSFIX:-1450}
max_clients=${OVPN_MAX_CLIENTS:-1024}
pki=/etc/openvpn/pki
legacy=/etc/openvpn/pki-legacy

# easy-rsa defaults to RSA 2048
export EASYRSA_KEY_SIZE=${EASYRSA_KEY_SIZE:-3072}

if [ ! -f $pki/ca.crt ] && [ ! -d $legacy ]; then
    cd /etc/openvpn
    EASYRSA_BATCH=1 /usr/share/easy-rsa/easyrsa init-pki
    EASYRSA_BATCH=1 EASYRSA_REQ_CN=$cn /usr/share/easy-rsa/easyrsa build-ca nopass
    openssl dhparam -dsaparam -out pki/dh.pem 3072
    EASYRSA_BATCH=1 EASYRSA_CERT_EXPIRE=3650 EASYRSA_REQ_CN=$cn /usr/share/easy-rsa/easyrsa build-server-full server nopass
    EASYRSA_BATCH=1 EASYRSA_CRL_DAYS=3650 EASYRSA_REQ_CN=$cn /usr/share/easy-rsa/easyrsa gen-crl
    cd -
fi

# renew expiring certificates, then move an old RSA 2048 PKI to RSA 3072
/usr/local/bin/renew-certs || echo "[entrypoint] certificate renewal failed"
/usr/local/bin/rotate-pki || echo "[entrypoint] PKI rotation failed"

# DH is used only by TLS 1.2 clients
dh_bits=$(openssl dhparam -in $pki/dh.pem -noout -text 2>/dev/null | sed -n 's/.*(\([0-9]*\) bit).*/\1/p')
if [ "${dh_bits:-0}" -lt 3072 ]; then
    openssl dhparam -dsaparam -out $pki/dh.pem.tmp 3072 2>/dev/null && mv $pki/dh.pem.tmp $pki/dh.pem
fi

# during a rotation the old CA stays trusted and cross-signs the new one
if [ -d $legacy/capath ]; then
    ca_line="capath $legacy/capath"
    crl_file=$legacy/crl-bundle.pem
    extra_certs="extra-certs $legacy/cross.crt"
else
    ca_line="ca $pki/ca.crt"
    crl_file=$pki/crl.pem
    extra_certs=""
fi

if [ ! -d /etc/openvpn/ccd ]; then
    mkdir -p /etc/openvpn/ccd
fi

if [ ! -d /etc/openvpn/run ]; then
    mkdir -p /etc/openvpn/run
fi

if [ ! -d /etc/openvpn/proxy ]; then
    mkdir -p /etc/openvpn/proxy
fi

if [ ! -d /etc/openvpn/status ]; then
    mkdir -p /etc/openvpn/status
else
    find  /etc/openvpn/status -name "*.vpn" -delete 2>/dev/null || true
fi

cat << EOF > /etc/openvpn/server.conf
dev $tun
dev-type tun
disable-dco
# The host configures the tun: a rootless container cannot set its address, MTU or routes
ifconfig-noexec
route-noexec
server $ovpn_network $ovpn_netmask
push "route $ovpn_network $ovpn_netmask"

topology subnet
client-config-dir /etc/openvpn/ccd

ifconfig-pool-persist host-to-net.pool 0

port $ovpn_port
max-clients $max_clients
explicit-exit-notify 1
script-security 3
float
multihome

tun-mtu $tun_mtu
mssfix $mssfix

tls-server
remote-cert-tls server
dh $pki/dh.pem
$ca_line
cert $pki/issued/server.crt
key $pki/private/server.key
$extra_certs
crl-verify $crl_file

client-connect /usr/local/bin/handle-connection
client-disconnect /usr/local/bin/handle-disconnection

# configuration for old easy RSA certs
remote-cert-ku e0 80
remote-cert-eku "TLS Web Client Authentication"

management /etc/openvpn/run/mgmt.sock unix

errors-to-stderr
keepalive 20 120
persist-tun
verb 3
EOF

exec "$@"
