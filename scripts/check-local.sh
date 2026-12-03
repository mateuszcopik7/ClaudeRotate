#!/bin/bash
# Fails if the source uses networking, or reads Keychain/DPAPI secrets.
set -euo pipefail
cd "$(dirname "$0")/.."
BAD='URLSession|URLRequest|NWConnection|CFNetwork|import Network|HttpClient|WebRequest|WebClient|System\.Net|TcpClient|UdpClient|socket\(|SecItem|kSecClass|ProtectedData|CommonCrypto|curl |wget '
if grep -nE "$BAD" mac/*.swift windows/*.cs windows/*.csproj; then
  echo "FAIL: network or secret-reading code found"; exit 1
fi
echo "ok: no network or secret-reading code in the source"
