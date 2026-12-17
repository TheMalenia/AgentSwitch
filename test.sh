set -eu
swiftc -module-cache-path "$TMPDIR/agentswitch-cache" -swift-version 6 Profiles.swift Shared.swift Checks.swift -o "$TMPDIR/profilechecks"
"$TMPDIR/profilechecks"
/opt/homebrew/bin/python3 -m unittest test_gemini
