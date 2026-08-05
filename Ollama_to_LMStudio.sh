#!/usr/bin/env bash
#
# Ollama to LM Studio
# Copyright (C) 2026  Sze Academy
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <http://www.gnu.org/licenses/>.
#
# Ollama to LM Studio (macOS)
# Creates symbolic links from Ollama models so they are visible in LM Studio.
# macOS port of Ollama_to_LMStudio.ps1. No administrator rights required.
#
# Edit any of the variables below to match your setup.

# --- Directory variables ---------------------------------------------------
# Ollama models directory (respects the OLLAMA_MODELS env var if set)
OLLAMA_MODELS_DIR="${OLLAMA_MODELS_DIR:-${OLLAMA_MODELS:-$HOME/.ollama/models}}"
MANIFEST_DIR="${MANIFEST_DIR:-$OLLAMA_MODELS_DIR/manifests/registry.ollama.ai}"
BLOB_DIR="${BLOB_DIR:-$OLLAMA_MODELS_DIR/blobs}"
# LM Studio models directory (set this to your LM Studio Models Directory)
PUBLIC_MODELS_DIR="${PUBLIC_MODELS_DIR:-$HOME/.lmstudio/models/lmstudio-community}"

# --- Options ---------------------------------------------------------------
DRY_RUN=0
HELP=0

for arg in "$@"; do
    case "$arg" in
        --dry-run|-n) DRY_RUN=1 ;;
        -h|--help)    HELP=1 ;;
        *) echo "Unknown option: $arg (use --help)" >&2; exit 1 ;;
    esac
done

usage() {
    cat <<'EOF'
Ollama to LM Studio (macOS)

Creates symbolic links from Ollama models so they appear in LM Studio.

Options:
  --dry-run, -n   Print the actions that would be taken without changing anything
  -h, --help      Show this help message

Edit the directory variables at the top of this script to match your setup.
EOF
}

if [ "$HELP" -eq 1 ]; then
    usage
    exit 0
fi

die() {
    echo "Error: $*" >&2
    exit 1
}

# --- Confirm directories ---------------------------------------------------
echo ""
echo "Confirming Directories:"
echo ""
echo "Manifest Directory: $MANIFEST_DIR"
echo "Blob Directory: $BLOB_DIR"
echo "LM Studio Models Directory: $PUBLIC_MODELS_DIR"

[ -d "$MANIFEST_DIR" ] || die "Manifest Directory not found: $MANIFEST_DIR"
[ -d "$BLOB_DIR" ] || die "Blob Directory not found: $BLOB_DIR"

if [ -d "$PUBLIC_MODELS_DIR" ]; then
    echo ""
    echo "LM Studio Models Directory Confirmed."
else
    if [ "$DRY_RUN" -eq 1 ]; then
        echo ""
        echo "[DRY RUN] Would create LM Studio Models Directory: $PUBLIC_MODELS_DIR"
    else
        mkdir -p "$PUBLIC_MODELS_DIR" || die "Could not create $PUBLIC_MODELS_DIR"
        echo ""
        echo "LM Studio Models Directory Created."
    fi
fi

# --- Explore the manifest directory and record manifest locations ----------
echo ""
echo "Exploring Manifest Directory:"
echo ""

manifest_locations=()
while IFS= read -r -d '' file; do
    manifest_locations+=("$file")
done < <(find "$MANIFEST_DIR" -type f -print0 2>/dev/null)

echo ""
echo "Found ${#manifest_locations[@]} manifest files"

# --- Collect model information ---------------------------------------------
model_names=()
model_quants=()
model_exts=()
model_trained_ons=()
model_files=()

for manifest in "${manifest_locations[@]}"; do
    # config digest -> config blob path
    config_digest=$(jq -r '.config.digest // empty' "$manifest" 2>/dev/null)
    [ -n "$config_digest" ] || continue
    model_config="$BLOB_DIR/sha256-$(echo "$config_digest" | sed 's/^sha256://')"
    [ -f "$model_config" ] || continue

    # model layer (mediaType ending in "model") -> model blob path
    model_file=""
    while IFS= read -r digest; do
        model_file="$BLOB_DIR/sha256-$(echo "$digest" | sed 's/^sha256://')"
    done < <(jq -r '.layers[] | select(.mediaType | endswith("model")) | .digest' "$manifest" 2>/dev/null)
    [ -n "$model_file" ] || continue

    quant=$(jq -r '.file_type // empty' "$model_config" 2>/dev/null)
    ext=$(jq -r '.model_format // empty' "$model_config" 2>/dev/null)
    trained_on=$(jq -r '.model_type // empty' "$model_config" 2>/dev/null)
    [ -n "$quant" ] || continue
    [ -n "$ext" ] || continue
    [ -n "$trained_on" ] || continue

    # model name = the parent directory of the manifest file
    model_name=$(basename "$(dirname "$manifest")")

    model_names+=("$model_name")
    model_quants+=("$quant")
    model_exts+=("$ext")
    model_trained_ons+=("$trained_on")
    model_files+=("$model_file")
done

# --- Display available models for selection ---------------------------------
echo ""
echo "Available Ollama Models:"
echo ""

count=0
for ((i = 0; i < ${#model_names[@]}; i++)); do
    count=$((i + 1))
    echo "[$count] ${model_names[$i]} - ${model_quants[$i]} - ${model_trained_ons[$i]}"
done

echo ""
echo "[0] Process all models"
echo "[x] Exit program"
echo ""
read -r -p "Enter the number of the model to process (0-$count, or x to exit): " selection

# --- Process selection ------------------------------------------------------
if [ "$selection" = "x" ] || [ "$selection" = "X" ]; then
    echo "Exiting program."
    exit 0
fi

models_to_process=()
if [ "$selection" = "0" ]; then
    echo "Processing all models..."
    for ((i = 0; i < ${#model_names[@]}; i++)); do
        models_to_process+=("$i")
    done
elif echo "$selection" | grep -qE '^[0-9]+$'; then
    selection_num=$((10#$selection))
    if [ "$selection_num" -ge 1 ] && [ "$selection_num" -le "${#model_names[@]}" ]; then
        idx=$((selection_num - 1))
        models_to_process+=("$idx")
        echo "Processing selected model: ${model_names[$idx]}"
    else
        echo "Invalid selection. Please run the script again and enter a valid number."
        exit 1
    fi
else
    echo "Invalid selection. Please run the script again and enter a valid number."
    exit 1
fi

# --- Process selected models -------------------------------------------------
for idx in "${models_to_process[@]}"; do
    model_name="${model_names[$idx]}"
    model_quant="${model_quants[$idx]}"
    model_ext="${model_exts[$idx]}"
    model_trained_on="${model_trained_ons[$idx]}"
    model_file="${model_files[$idx]}"

    link_name="$model_name-$model_trained_on-$model_quant.$model_ext"
    link_path="$PUBLIC_MODELS_DIR/$model_name/$link_name"

    echo ""
    echo "Processing model: $model_name"
    echo "Quant: $model_quant"
    echo "Extension: $model_ext"
    echo "Number of Parameters: $model_trained_on"
    echo "Model file: $model_file"
    echo "Symbolic link path: $link_path"

    if [ -d "$PUBLIC_MODELS_DIR/$model_name" ]; then
        if [ -e "$link_path" ] || [ -L "$link_path" ]; then
            echo "Found existing symbolic link. Skipping."
            continue
        fi
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        echo "[DRY RUN] Would create directory: $PUBLIC_MODELS_DIR/$model_name"
        echo "[DRY RUN] Would create symbolic link: $link_path -> $model_file"
        continue
    fi

    mkdir -p "$PUBLIC_MODELS_DIR/$model_name" || die "Could not create directory for $model_name"
    echo ""
    echo "Creating symbolic link for $model_file..."
    ln -s "$model_file" "$link_path" || die "Could not create symbolic link: $link_path"
done

echo ""
echo ""
echo "*********************"
echo "Ollama to LM Studio complete."
echo "Set the Models Directory in LM Studio to $PUBLIC_MODELS_DIR"
echo "*********************"
