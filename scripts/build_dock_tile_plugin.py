#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
# Copyright (c) 2026 OShell contributors
"""Build NSDockTilePlugIn bundle and multi-theme .icns assets so Dock retains the chosen theme icon after quit."""
import argparse
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
THEMES = (
    'carbon-signal',
    'titanium-pulse',
    'obsidian-amber',
    'alabaster-ink',
    'nordic-slate',
)

OBJC_SOURCE = r"""// SPDX-License-Identifier: GPL-3.0-only
#import <AppKit/AppKit.h>
#import <CoreFoundation/CoreFoundation.h>

#ifndef OSHELL_DOCK_PLUGIN_CLASS
#define OSHELL_DOCK_PLUGIN_CLASS OShellDockTilePlugin_app_oshell_mac
#endif

#ifndef OSHELL_ICON_PREFIX
#define OSHELL_ICON_PREFIX @"OShell"
#endif

static NSString *const kVisualThemeNotification = @"app.oshell.visualThemeDockTileChanged";
static CFStringRef const kThemeKey = CFSTR("OShell.visualTheme.id");
static CFStringRef const kSyncIconKey = CFSTR("OShell.visualTheme.syncDockIcon");

@interface OSHELL_DOCK_PLUGIN_CLASS : NSObject <NSDockTilePlugIn>
@end

@implementation OSHELL_DOCK_PLUGIN_CLASS {
    __weak NSDockTile *_dockTile;
    BOOL _observing;
}

- (void)dealloc {
    if (_observing) {
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    }
}

- (NSBundle *)enclosingAppBundle {
    NSURL *pluginURL = [[NSBundle bundleForClass:[self class]] bundleURL];
    // .../App.app/Contents/PlugIns/Plugin.docktileplugin -> .../App.app
    NSURL *appURL = [[[pluginURL URLByDeletingLastPathComponent] URLByDeletingLastPathComponent] URLByDeletingLastPathComponent];
    return appURL ? [NSBundle bundleWithURL:appURL] : nil;
}

- (NSString *)preferenceDomainForApp:(NSBundle *)appBundle {
    NSString *host = [appBundle objectForInfoDictionaryKey:@"OShellHostBundleIdentifier"];
    if ([host isKindOfClass:[NSString class]] && host.length > 0) {
        return host;
    }
    NSString *bundleID = [appBundle bundleIdentifier];
    if ([bundleID isKindOfClass:[NSString class]] && bundleID.length > 0) {
        return bundleID;
    }
    return @"app.oshell.mac";
}

- (void)setDockTile:(NSDockTile *)dockTile {
    _dockTile = dockTile;
    if (dockTile != nil) {
        if (!_observing) {
            [[NSDistributedNotificationCenter defaultCenter]
                addObserver:self
                   selector:@selector(handleThemeNotification:)
                       name:kVisualThemeNotification
                     object:nil
         suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
            _observing = YES;
        }
        [self refreshDockTile:dockTile];
    } else if (_observing) {
        [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
        _observing = NO;
    }
}

- (void)handleThemeNotification:(NSNotification *)note {
    NSDockTile *tile = _dockTile;
    if (tile != nil) {
        [self refreshDockTile:tile];
    }
}

- (void)refreshDockTile:(NSDockTile *)dockTile {
    NSBundle *appBundle = [self enclosingAppBundle];
    CFStringRef domain = (__bridge CFStringRef)[self preferenceDomainForApp:appBundle];
    CFPreferencesAppSynchronize(domain);

    Boolean keyExists = false;
    Boolean syncIcon = CFPreferencesGetAppBooleanValue(kSyncIconKey, domain, &keyExists);
    if (!keyExists) {
        syncIcon = true;
    }

    NSString *themeID = nil;
    CFPropertyListRef rawTheme = CFPreferencesCopyAppValue(kThemeKey, domain);
    if (rawTheme != NULL) {
        if (CFGetTypeID(rawTheme) == CFStringGetTypeID()) {
            themeID = [(__bridge NSString *)rawTheme copy];
        }
        CFRelease(rawTheme);
    }

    if (!syncIcon || themeID.length == 0 || [themeID isEqualToString:@"classic"]) {
        if (dockTile.contentView != nil) {
            dockTile.contentView = nil;
            [dockTile display];
        }
        return;
    }

    NSString *icnsName = [NSString stringWithFormat:@"%@-%@", OSHELL_ICON_PREFIX, themeID];
    NSURL *icnsURL = [appBundle URLForResource:icnsName withExtension:@"icns"];
    NSImage *icon = icnsURL != nil ? [[NSImage alloc] initWithContentsOfURL:icnsURL] : nil;
    if (icon == nil) {
        if (dockTile.contentView != nil) {
            dockTile.contentView = nil;
            [dockTile display];
        }
        return;
    }

    NSSize tileSize = dockTile.size;
    if (tileSize.width <= 0 || tileSize.height <= 0) {
        tileSize = NSMakeSize(128, 128);
    }
    NSImageView *view = [dockTile.contentView isKindOfClass:[NSImageView class]]
        ? (NSImageView *)dockTile.contentView
        : nil;
    if (view == nil) {
        view = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, tileSize.width, tileSize.height)];
        view.imageScaling = NSImageScaleProportionallyUpOrDown;
        view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        dockTile.contentView = view;
    } else {
        view.frame = NSMakeRect(0, 0, tileSize.width, tileSize.height);
    }
    view.image = icon;
    [dockTile display];
}

@end
"""


def ensure_theme_icns(cache_dir: Path, local_terminal: bool, resources_dir: Path) -> None:
    prefix = 'LocalTerminal' if local_terminal else 'OShell'
    variant_cache = cache_dir / ('theme-icns-local' if local_terminal else 'theme-icns-main')
    variant_cache.mkdir(parents=True, exist_ok=True)
    resources_dir.mkdir(parents=True, exist_ok=True)

    icon_script_mtime = int((ROOT / 'scripts/icon.swift').stat().st_mtime)
    stamp = variant_cache / '.icon-script-mtime'
    stale = not stamp.exists() or stamp.read_text().strip() != str(icon_script_mtime)

    for theme in THEMES:
        cached_icns = variant_cache / f'{prefix}-{theme}.icns'
        if stale or not cached_icns.is_file():
            with tempfile.TemporaryDirectory(dir=variant_cache, prefix='iconset-') as tmp:
                iconset = Path(tmp) / f'{prefix}-{theme}.iconset'
                cmd = ['swift', str(ROOT / 'scripts/icon.swift'), str(iconset), '--theme', theme]
                if local_terminal:
                    cmd.append('--local-terminal')
                subprocess.run(cmd, check=True)
                subprocess.run(['iconutil', '-c', 'icns', str(iconset), '-o', str(cached_icns)], check=True)
        shutil.copy2(cached_icns, resources_dir / cached_icns.name)

    stamp.write_text(str(icon_script_mtime))


def build(cache_dir: Path, arch: str, minimum: str, contents_dir: Path, local_terminal: bool = False) -> Path:
    cache_dir = cache_dir.resolve()
    contents_dir = contents_dir.resolve()
    ensure_theme_icns(cache_dir, local_terminal=local_terminal, resources_dir=contents_dir / 'Resources')

    if local_terminal:
        plugin_name = 'OTermDockTilePlugin'
        bundle_id = 'app.oshell.local-terminal.dock-tile-plugin'
        principal_class = 'OTermDockTilePlugin_app_oshell_local_terminal'
        icon_prefix = 'LocalTerminal'
    else:
        plugin_name = 'OShellDockTilePlugin'
        bundle_id = 'app.oshell.mac.dock-tile-plugin'
        principal_class = 'OShellDockTilePlugin_app_oshell_mac'
        icon_prefix = 'OShell'

    plugin_bundle = contents_dir / 'PlugIns' / f'{plugin_name}.docktileplugin'
    macos_dir = plugin_bundle / 'Contents' / 'MacOS'
    if plugin_bundle.exists():
        shutil.rmtree(plugin_bundle)
    macos_dir.mkdir(parents=True, exist_ok=True)

    binary_path = macos_dir / plugin_name
    build_tmp = cache_dir / f'docktile-src-{arch}-{plugin_name}'
    build_tmp.mkdir(parents=True, exist_ok=True)
    src_file = build_tmp / 'DockTilePlugin.m'
    src_file.write_text(OBJC_SOURCE, encoding='utf-8')

    subprocess.run([
        'clang',
        '-fobjc-arc',
        '-Os',
        '-bundle',
        '-arch', arch,
        f'-mmacosx-version-min={minimum}',
        f'-DOSHELL_DOCK_PLUGIN_CLASS={principal_class}',
        f'-DOSHELL_ICON_PREFIX=@"{icon_prefix}"',
        f'-ffile-prefix-map={build_tmp}=/OShell',
        f'-fdebug-prefix-map={build_tmp}=/OShell',
        '-framework', 'AppKit',
        '-framework', 'Foundation',
        '-framework', 'CoreFoundation',
        str(src_file),
        '-o', str(binary_path),
    ], check=True)

    subprocess.run(['xcrun', 'strip', '-S', '-x', str(binary_path)], check=True)
    subprocess.run(['codesign', '--force', '--sign', '-', str(binary_path)], check=True, capture_output=True)

    info_plist = {
        'CFBundleDevelopmentRegion': 'zh_CN',
        'CFBundleDisplayName': f'{plugin_name}',
        'CFBundleExecutable': plugin_name,
        'CFBundleIdentifier': bundle_id,
        'CFBundleInfoDictionaryVersion': '6.0',
        'CFBundleName': plugin_name,
        'CFBundlePackageType': 'BNDL',
        'CFBundleShortVersionString': '1.0',
        'CFBundleSupportedPlatforms': ['MacOSX'],
        'CFBundleVersion': '1',
        'LSMinimumSystemVersion': minimum,
        'NSPrincipalClass': principal_class,
    }
    (plugin_bundle / 'Contents' / 'Info.plist').write_bytes(plistlib.dumps(info_plist))
    subprocess.run(['codesign', '--force', '--sign', '-', str(plugin_bundle)], check=True, capture_output=True)
    return plugin_bundle


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('cache_dir', type=Path)
    parser.add_argument('arch', choices=['arm64', 'x86_64'])
    parser.add_argument('minimum')
    parser.add_argument('contents_dir', type=Path)
    parser.add_argument('--local-terminal', action='store_true')
    args = parser.parse_args()
    build(args.cache_dir, args.arch, args.minimum, args.contents_dir, local_terminal=args.local_terminal)


if __name__ == '__main__':
    main()
