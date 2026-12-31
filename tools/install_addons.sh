#!/usr/bin/env bash
# Installs the pinned Godot addons into <project>/addons. Binaries are not committed (≈450 MB);
# rerun this after cloning. Needs: gh (logged in, for the voxel CI artifact), unzip.
set -euo pipefail
with_templates=0
with_anim=0
if [ "${1:-}" = "--with-templates" ]; then with_templates=1; shift; fi
if [ "${1:-}" = "--with-anim" ]; then with_anim=1; shift; fi
PROJECT="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
TERRAIN3D_TAG="v1.1.0-stable"          # TokisanGames/Terrain3D, supports Godot 4.5-4.8
EFFEKSEER_TAG="1.80.5.1"               # effekseer/EffekseerForGodot4
VOXEL_RUN_ID="${VOXEL_RUN_ID:-52340802173}"  # Zylann/godot_voxel master CI run with the 'libvoxel' GDExtension artifact
VOXEL_REF="master"                     # editor/ icons + .gdextension come from this ref
LIMBOAI_TAG="v1.9.0"                   # limbonaut/limboai, GDExtension build for Godot 4.8
LIMBOAI_SHA256="c518d61e2d9e4e8a1224eb2f92181af6ad3f4f407948db5b584e9c1cc435da53"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$PROJECT/addons"

echo "Terrain3D $TERRAIN3D_TAG"
gh release download "$TERRAIN3D_TAG" -R TokisanGames/Terrain3D -p "Terrain3D_${TERRAIN3D_TAG}.zip" -D "$tmp/t3d"
unzip -qo "$tmp/t3d/"*.zip -d "$tmp/t3d"
rm -rf "$PROJECT/addons/terrain_3d"; cp -R "$tmp/t3d/addons/terrain_3d" "$PROJECT/addons/"

echo "Effekseer $EFFEKSEER_TAG"
gh release download "$EFFEKSEER_TAG" -R effekseer/EffekseerForGodot4 -D "$tmp/efk"
unzip -qo "$tmp/efk/"*.zip -d "$tmp/efk"
rm -rf "$PROJECT/addons/effekseer"; cp -R "$(find "$tmp/efk" -type d -path '*/addons/effekseer' | head -1)" "$PROJECT/addons/"

echo "Voxel Tools (GDExtension, CI run $VOXEL_RUN_ID)"
if ! gh run download "$VOXEL_RUN_ID" -R Zylann/godot_voxel -n libvoxel -D "$tmp/vox/bin" 2>/dev/null; then
  echo "  pinned artifact expired; falling back to latest master build" >&2
  VOXEL_RUN_ID="$(gh api 'repos/Zylann/godot_voxel/actions/artifacts?per_page=100' \
    --jq '[.artifacts[] | select(.name=="libvoxel" and .expired==false and .workflow_run.head_branch=="master")][0].workflow_run.id')"
  gh run download "$VOXEL_RUN_ID" -R Zylann/godot_voxel -n libvoxel -D "$tmp/vox/bin"
  echo "  used run $VOXEL_RUN_ID — update VOXEL_RUN_ID in this script" >&2
fi
dest="$PROJECT/addons/zylann.voxel"; rm -rf "$dest"; mkdir -p "$dest"
mv "$tmp/vox/bin" "$dest/bin"
gh api "repos/Zylann/godot_voxel/contents/project/addons/zylann.voxel/voxel.gdextension-release?ref=$VOXEL_REF" --jq .content | base64 -d > "$dest/voxel.gdextension"
git clone -q --depth 1 --branch "$VOXEL_REF" --filter=blob:none --sparse https://github.com/Zylann/godot_voxel.git "$tmp/vox/src"
git -C "$tmp/vox/src" sparse-checkout set project/addons/zylann.voxel/editor
cp -R "$tmp/vox/src/project/addons/zylann.voxel/editor" "$dest/editor"

echo "LimboAI $LIMBOAI_TAG"
mkdir -p "$tmp/limboai"
gh release download "$LIMBOAI_TAG" -R limbonaut/limboai -p "limboai+${LIMBOAI_TAG}.gdextension-4.8.zip" -D "$tmp/limboai"
limbo_zip="$tmp/limboai/limboai+${LIMBOAI_TAG}.gdextension-4.8.zip"
echo "$LIMBOAI_SHA256  $limbo_zip" | shasum -a 256 -c -
unzip -qo "$limbo_zip" "addons/limboai/*" -d "$tmp/limboai"
rm -rf "$PROJECT/addons/limboai"; cp -R "$tmp/limboai/addons/limboai" "$PROJECT/addons/"

# Godot 4.8 crashes (SIGSEGV on exit) on the first headless import of a project that has new
# GDExtensions; the second import succeeds. Import twice so the project is ready to open/run.
if command -v godot >/dev/null && [ -f "$PROJECT/project.godot" ]; then
  echo "Importing project (twice, see note above)"
  bash -c 'godot --headless --path "$1" --import' _ "$PROJECT" >/dev/null 2>&1 || true
  godot --headless --path "$PROJECT" --import >/dev/null 2>&1
fi

echo "Done. Addons in $PROJECT/addons"

# Optional (--with-templates): install the Godot 4.8 macOS export template from the official
# release tpz after verifying the release's SHA512-SUMS.txt; only templates/macos.zip is kept.
if [ "$with_templates" = "1" ]; then
  TEMPLATE_TAG="4.8-stable"
  TEMPLATE_VERSION="4.8.stable"
  TEMPLATE_TPZ="Godot_v${TEMPLATE_TAG}_export_templates.tpz"
  RELEASE_URL="https://github.com/godotengine/godot/releases/download/4.8-stable"
  case "$(uname -s)" in
    Darwin) template_root="$HOME/Library/Application Support/Godot/export_templates" ;;
    *) template_root="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates" ;;
  esac
  if [ -f "$template_root/$TEMPLATE_VERSION/macos.zip" ]; then
    echo "macOS export template already installed in $template_root/$TEMPLATE_VERSION"
  else
    echo "Godot $TEMPLATE_TAG macOS export template"
    mkdir -p "$tmp/templates"
    curl -fL --retry 3 -o "$tmp/templates/$TEMPLATE_TPZ" "$RELEASE_URL/$TEMPLATE_TPZ"
    curl -fL --retry 3 -o "$tmp/templates/SHA512-SUMS.txt" "$RELEASE_URL/SHA512-SUMS.txt"
    expected="$(grep -E "[[:space:]]\*?${TEMPLATE_TPZ}\$" "$tmp/templates/SHA512-SUMS.txt" | awk '{print $1}' | head -n 1)"
    if [ -z "$expected" ]; then
      echo "  $TEMPLATE_TPZ not found in SHA512-SUMS.txt" >&2; exit 1
    fi
    echo "$expected  $tmp/templates/$TEMPLATE_TPZ" | shasum -a 512 -c -
    mkdir -p "$template_root/$TEMPLATE_VERSION"
    unzip -qo -j "$tmp/templates/$TEMPLATE_TPZ" "templates/macos.zip" -d "$template_root/$TEMPLATE_VERSION"
    printf '%s' "$TEMPLATE_VERSION" > "$template_root/$TEMPLATE_VERSION/version.txt"
    echo "  installed $(du -sh "$template_root/$TEMPLATE_VERSION/macos.zip" | cut -f1) macOS template in $template_root/$TEMPLATE_VERSION"
  fi
fi

# Optional (--with-anim): dev-only source for tools/bake_jump_anim.gd. Downloads the
# Quaternius "Universal Animation Library (Standard)" zip (CC0 1.0), verifies its sha256 and
# extracts its .glb to .dl/ual.glb (ignored by Godot via .dl/.gdignore; not committed).
if [ "$with_anim" = "1" ]; then
  ANIM_URL="https://store.godotengine.org/asset/quaternius/universal-animation-library/download/44/"
  ANIM_SHA256="18ff1a7215f4852b320203e8aaf02a1578b5c8eef9027fbaedfcedc7b85a3ac2"
  if [ -f "$PROJECT/.dl/ual.glb" ]; then
    echo "Universal Animation Library source already present in $PROJECT/.dl/ual.glb"
  else
    echo "Universal Animation Library (Quaternius, CC0 1.0)"
    mkdir -p "$PROJECT/.dl"
    curl -fL --retry 3 -o "$tmp/ual.zip" "$ANIM_URL"
    echo "$ANIM_SHA256  $tmp/ual.zip" | shasum -a 256 -c -
    unzip -qo "$tmp/ual.zip" -d "$tmp/ual"
    glb="$(find "$tmp/ual" -type f \( -iname '*animation*.glb' -o -iname '*standard*.glb' -o -iname '*ual*.glb' \) | head -n 1 || true)"
    if [ -z "$glb" ]; then
      glb="$(find "$tmp/ual" -type f -iname '*.glb' | head -n 1 || true)"
    fi
    if [ -z "$glb" ]; then
      echo "  no .glb found in $ANIM_URL" >&2; exit 1
    fi
    cp "$glb" "$PROJECT/.dl/ual.glb"
    touch "$PROJECT/.dl/.gdignore"
    echo "  saved $PROJECT/.dl/ual.glb (dev-only, not committed)"
  fi

  UAL2_URL="https://opengameart.org/sites/default/files/universal_animation_library_2standard.zip"
  UAL2_SHA256="ec0e40d6d78fe9aaad59e322f40865a8675c22f0745e291622e54520391a9217"
  if [ -f "$PROJECT/.dl/ual2.glb" ]; then
    echo "Universal Animation Library 2 Standard source already present in $PROJECT/.dl/ual2.glb"
  else
    echo "Universal Animation Library 2 Standard (Quaternius, CC0 1.0)"
    mkdir -p "$PROJECT/.dl"
    curl -fL --retry 3 -o "$tmp/ual2.zip" "$UAL2_URL"
    echo "$UAL2_SHA256  $tmp/ual2.zip" | shasum -a 256 -c -
    unzip -qo "$tmp/ual2.zip" -d "$tmp/ual2"
    glb2="$(find "$tmp/ual2" -type f -iname '*.glb' | head -n 1 || true)"
    if [ -z "$glb2" ]; then
      echo "  no .glb found in $UAL2_URL" >&2; exit 1
    fi
    cp "$glb2" "$PROJECT/.dl/ual2.glb"
    touch "$PROJECT/.dl/.gdignore"
    echo "  saved $PROJECT/.dl/ual2.glb (dev-only, not committed)"
  fi
fi
