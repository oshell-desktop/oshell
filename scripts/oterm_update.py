# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 OShell contributors
"""Signed metadata format for standalone oTerm DMG distribution and in-app updates."""
import base64
import json
import re

PAYLOAD_FORMAT = 'OShell.oterm-update.v1'
STATIC_FORMAT = 'OShell.static-oterm-updates.v1'
MARKER_PREFIX = 'oshell-oterm-v1'
MAX_ENVELOPE_BYTES = 32768
SHA256_RE = re.compile(r'^[a-f0-9]{64}$')


def artifact_name(version, suffix):
    return f'oTerm-{version}-{suffix}.dmg'


def marker_comment(suffix, signed_metadata):
    return f'<!-- {MARKER_PREFIX}:{suffix}:{signed_metadata} -->'


def find_markers(body, suffix=None):
    if suffix is None:
        return re.findall(r'<!-- ' + re.escape(MARKER_PREFIX) + r':([^:]+):([A-Za-z0-9+/=]+) -->', body)
    return re.findall(r'<!-- ' + re.escape(MARKER_PREFIX) + r':' + re.escape(suffix) + r':([A-Za-z0-9+/=]+) -->', body)


def build_payload(*, repository, tag, version, build, suffix, minimum, file_name, size, sha256):
    return {
        'format': PAYLOAD_FORMAT,
        'repository': repository,
        'tag': tag,
        'version': version,
        'build': str(build),
        'flavor': suffix,
        'minimumSystemVersion': minimum,
        'file': file_name,
        'size': int(size),
        'sha256': sha256.lower(),
        'url': f'https://github.com/{repository}/releases/download/{tag}/{file_name}',
    }


def encode_payload(payload):
    return json.dumps(payload, sort_keys=True, separators=(',', ':')).encode('utf-8')


def sign_payload(payload, private_key):
    """Sign canonical UTF-8 payload bytes with an Ed25519PrivateKey and return Base64 envelope."""
    raw_payload = encode_payload(payload)
    signature = private_key.sign(raw_payload)
    envelope = {
        'payload': base64.b64encode(raw_payload).decode('ascii'),
        'signature': base64.b64encode(signature).decode('ascii'),
    }
    return base64.b64encode(json.dumps(envelope, sort_keys=True, separators=(',', ':')).encode('utf-8')).decode('ascii')


def parse_envelope(encoded):
    """Decode a Base64 signed oTerm envelope without requiring cryptography."""
    raw = base64.b64decode(encoded, validate=True)
    if len(raw) > MAX_ENVELOPE_BYTES:
        raise ValueError('Signed oTerm metadata exceeds maximum size')
    envelope = json.loads(raw.decode('utf-8'))
    if not isinstance(envelope, dict) or set(envelope.keys()) != {'payload', 'signature'}:
        raise ValueError('Invalid signed oTerm metadata envelope')
    payload_bytes = base64.b64decode(envelope['payload'], validate=True)
    signature_bytes = base64.b64decode(envelope['signature'], validate=True)
    if len(payload_bytes) > MAX_ENVELOPE_BYTES or len(signature_bytes) != 64:
        raise ValueError('Invalid signed oTerm payload or Ed25519 signature length')
    payload = json.loads(payload_bytes.decode('utf-8'))
    if not isinstance(payload, dict):
        raise ValueError('Invalid signed oTerm payload object')
    return payload, payload_bytes, signature_bytes


def validate_payload(payload, *, repository, tag, version, build=None, suffix, minimum, file_name, size, sha256=None):
    expected_url = f'https://github.com/{repository}/releases/download/{tag}/{file_name}'
    if payload.get('format') != PAYLOAD_FORMAT:
        raise ValueError('Unexpected oTerm metadata format')
    if payload.get('repository') != repository or payload.get('tag') != tag or payload.get('version') != version:
        raise ValueError('Signed oTerm repository, tag or version mismatch')
    if payload.get('flavor') != suffix or payload.get('minimumSystemVersion') != minimum:
        raise ValueError('Signed oTerm platform or deployment target mismatch')
    if payload.get('file') != file_name or payload.get('url') != expected_url:
        raise ValueError('Signed oTerm download URL or file name mismatch')
    actual_build = payload.get('build')
    if not isinstance(actual_build, str) or not re.fullmatch(r'[1-9][0-9]{0,17}', actual_build):
        raise ValueError('Invalid signed oTerm build number')
    if build is not None and actual_build != str(build):
        raise ValueError('Signed oTerm build number mismatch')
    if type(payload.get('size')) is not int or payload['size'] != int(size) or payload['size'] <= 0:
        raise ValueError('Signed oTerm archive size mismatch')
    actual_sha = payload.get('sha256')
    if not isinstance(actual_sha, str) or not SHA256_RE.fullmatch(actual_sha):
        raise ValueError('Invalid signed oTerm SHA-256 digest')
    if sha256 is not None and actual_sha != sha256.lower():
        raise ValueError('Signed oTerm SHA-256 mismatch')
    return payload


def verify_envelope(encoded, public_key_b64):
    """Verify Ed25519 signature over canonical payload bytes and return parsed payload."""
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
    payload, payload_bytes, signature_bytes = parse_envelope(encoded)
    key = Ed25519PublicKey.from_public_bytes(base64.b64decode(public_key_b64, validate=True))
    key.verify(signature_bytes, payload_bytes)
    return payload
