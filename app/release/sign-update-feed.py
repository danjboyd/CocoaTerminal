#!/usr/bin/env python3
# SPDX-License-Identifier: LGPL-2.1-or-later
# Copyright (C) 2026 Daniel Boyd
"""Signs a gnustep-packager update feed for CocoaTerminal's release job.

For every asset in the feed it adds the two signatures the updater requires
(gnustep-packager docs/update-feed-contract.md):
- edSignature: Ed25519 over the asset file's bytes;
- versionSignature: Ed25519 over "gnustep-packager-update-v1", the package id,
  the release version, the channel, the asset platform and the asset's lowercase
  sha256, joined by "\\n" with no trailing newline.
Before signing, each file's size and sha256 must match the feed. After signing,
both signatures are verified with the public key. Signing uses OpenSSL 3
(`openssl pkeyutl -rawin`), so no Python packages are needed.

Usage:
  sign-update-feed.py --self-test
  sign-update-feed.py --feed F.update-feed.json --assets DIR --public-key BASE64
      with the PEM private key in the file named by the environment variable
      COT_UPDATE_KEY_FILE (written by the job from its secret, deleted after).

The private key is read only by openssl, from that file; this script never
prints, logs or copies it.
"""
import argparse, base64, hashlib, json, os, subprocess, sys, tempfile

TEST_SEED_HEX = "676e75737465702d7061636b616765722074657374206b65792c206e65766572"
TEST_PUBLIC = "Ll6BcPIwCiJWeu8fUhAG52rU62luKpZdTNsdJBfgxIs="
TEST_ED = "OontQOUseqhwI8bs9WutMZpDP8CsAJ7VAmIO0CC3B40C29NAXAk7mHaLJVtbDOQxK+tUxuneXomb1b8VAoQ7Bw=="
TEST_VERSION = "OznddanxdN2fuBl7/hJlwqj+rFthQ+ItcaDcH25RKtjymCuDudMpn+23Ynocc+6d8im05LYjMhCWnaGyK39+BA=="
# DER prefixes for Ed25519 keys (RFC 8410): private (PKCS#8) and public (SPKI).
PRIVATE_PREFIX = bytes.fromhex("302e020100300506032b657004220420")
PUBLIC_PREFIX = bytes.fromhex("302a300506032b6570032100")


def fail(message):
    sys.exit("sign-update-feed.py: " + message)


def pem(label, der):
    body = base64.encodebytes(der).decode("ascii")
    return f"-----BEGIN {label}-----\n{body}-----END {label}-----\n"


def openssl(args, data=None):
    result = subprocess.run(["openssl"] + args, input=data, capture_output=True)
    return result


def sign(key_file, message, work):
    path = os.path.join(work, "message.bin")
    with open(path, "wb") as handle:
        handle.write(message)
    result = openssl(["pkeyutl", "-sign", "-inkey", key_file, "-rawin", "-in", path])
    if result.returncode != 0 or len(result.stdout) != 64:
        fail("openssl couldn't sign (is the key an Ed25519 PEM private key?)")
    return base64.b64encode(result.stdout).decode("ascii")


def verify(public_b64, message, signature_b64, work):
    try:
        raw = base64.b64decode(public_b64.strip(), validate=True)
    except ValueError:
        raw = b""
    if len(raw) != 32:
        fail("the public key isn't 32 bytes of base64")
    public_file = os.path.join(work, "public.pem")
    with open(public_file, "w", encoding="ascii") as handle:
        handle.write(pem("PUBLIC KEY", PUBLIC_PREFIX + raw))
    message_file = os.path.join(work, "verify.bin")
    signature_file = os.path.join(work, "signature.bin")
    with open(message_file, "wb") as handle:
        handle.write(message)
    with open(signature_file, "wb") as handle:
        handle.write(base64.b64decode(signature_b64))
    result = openssl(["pkeyutl", "-verify", "-pubin", "-inkey", public_file, "-rawin", "-in", message_file,
                      "-sigfile", signature_file])
    return result.returncode == 0


def version_message(package_id, version, channel, platform, sha256):
    parts = ["gnustep-packager-update-v1", package_id, version, channel, platform, sha256.lower()]
    for part in parts:
        if not part or "\n" in part or "\r" in part:
            fail(f"a part of the signed message is empty or has a line break: {part!r}")
    return "\n".join(parts).encode("utf-8")


def self_test():
    with tempfile.TemporaryDirectory() as work:
        key_file = os.path.join(work, "test-key.pem")
        with open(key_file, "w", encoding="ascii") as handle:
            handle.write(pem("PRIVATE KEY", PRIVATE_PREFIX + bytes.fromhex(TEST_SEED_HEX)))
        asset = b"not really an installer"
        digest = hashlib.sha256(asset).hexdigest()
        checks = [
            (digest == "110499c3d4d34a94a1ea70ae7e7353d32708e043bc0ccee13ec9fbdb7a9d20b1", "sha256"),
            (sign(key_file, asset, work) == TEST_ED, "edSignature"),
            (sign(key_file, version_message("com.example.MyGNUstepApp", "1.2.3", "stable", "windows-x64", digest),
                  work) == TEST_VERSION, "versionSignature"),
            (verify(TEST_PUBLIC, asset, TEST_ED, work), "verify edSignature"),
            (not verify(TEST_PUBLIC, asset + b"!", TEST_ED, work), "a changed file fails to verify"),
        ]
        for ok, name in checks:
            print(("PASS " if ok else "FAIL ") + name)
        if not all(ok for ok, _ in checks):
            sys.exit(1)
        print("self-test: matches gnustep-packager's test vector")


def sign_feed(feed_path, asset_dir, public_b64):
    key_file = os.environ.get("COT_UPDATE_KEY_FILE", "")
    if not key_file or not os.path.isfile(key_file):
        fail("COT_UPDATE_KEY_FILE doesn't name the private key file")
    if public_b64 == TEST_PUBLIC:
        fail("that's the documentation's test key; use the app's own")
    with open(feed_path, encoding="utf-8") as handle:
        feed = json.load(handle)
    package_id = feed["package"]["id"]
    channel = feed.get("channel") or "stable"
    signed = 0
    with tempfile.TemporaryDirectory() as work:
        for release in feed["releases"]:
            version = release["version"]
            for asset in release["assets"]:
                path = os.path.join(asset_dir, asset["name"])
                if not os.path.isfile(path):
                    fail(f"{asset['name']} isn't in {asset_dir}")
                with open(path, "rb") as handle:
                    data = handle.read()
                if hashlib.sha256(data).hexdigest() != asset["sha256"].lower():
                    fail(f"{asset['name']}: its sha256 doesn't match the feed")
                if "sizeBytes" in asset and asset["sizeBytes"] != len(data):
                    fail(f"{asset['name']}: its size doesn't match the feed")
                message = version_message(package_id, version, channel, asset["platform"], asset["sha256"])
                asset["edSignature"] = sign(key_file, data, work)
                asset["versionSignature"] = sign(key_file, message, work)
                if not (verify(public_b64, data, asset["edSignature"], work) and
                        verify(public_b64, message, asset["versionSignature"], work)):
                    fail(f"{asset['name']}: the signatures don't verify with the public key given")
                signed += 1
    if signed == 0:
        fail("the feed has no assets")
    with open(feed_path, "w", encoding="utf-8") as handle:
        json.dump(feed, handle, indent=2)
        handle.write("\n")
    print(f"sign-update-feed.py: signed {signed} asset(s) in {os.path.basename(feed_path)}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--feed")
    parser.add_argument("--assets")
    parser.add_argument("--public-key")
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif args.feed and args.assets and args.public_key:
        sign_feed(args.feed, args.assets, args.public_key)
    else:
        parser.error("give --self-test, or --feed, --assets and --public-key")


if __name__ == "__main__":
    main()
