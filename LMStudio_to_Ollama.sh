#!/usr/bin/env bash
#
# LM Studio to Ollama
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
# LM Studio to Ollama (macOS)
# Registers LM Studio models with Ollama and replaces Ollama GGUF blobs with
# symbolic links to the original files to save disk space.
# Supports both GGUF models and MLX / safetensors model directories.
# macOS port of LMStudio_to_Ollama.ps1. No administrator rights required.
#
# Ollama must be running, as this uses the "ollama create" command.
# Importing MLX/safetensors models requires Ollama 0.19.0 or newer.  NOTE: This is still experimental and may not work for all models.  MLX/safetensors models are stored as-is in Ollama's blob store (no symlink replacement).
# MLX doesn't seem to be supported by Ollama yet.

set -o pipefail
shopt -s nullglob

# --- Directory variables ---------------------------------------------------
LMSTUDIO_MODELS_DIR="${LMSTUDIO_MODELS_DIR:-$HOME/.lmstudio/models/lmstudio-community}"
# Ollama models directory (respects the OLLAMA_MODELS env var if set)
OLLAMA_MODELS_DIR="${OLLAMA_MODELS_DIR:-${OLLAMA_MODELS:-$HOME/.ollama/models}}"
OLLAMA_BLOBS_DIR="${OLLAMA_BLOBS_DIR:-$OLLAMA_MODELS_DIR/blobs}"
OLLAMA_MANIFESTS_DIR="${OLLAMA_MANIFESTS_DIR:-$OLLAMA_MODELS_DIR/manifests/registry.ollama.ai}"
TEMP_MODELFILE_DIR="${TEMP_MODELFILE_DIR:-$TMPDIR/ollama_modelfiles}"
# Path to the ollama CLI. Leave empty for automatic detection.
OLLAMA_BIN="${OLLAMA_BIN:-}"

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
LM Studio to Ollama (macOS)

Registers LM Studio models (GGUF or MLX/safetensors) with Ollama and
replaces Ollama GGUF blobs with symbolic links to the original LM Studio
files to save disk space. Ollama must be running. Importing MLX/safetensors
models requires Ollama 0.19.0 or newer.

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

find_ollama_bin() {
    if [ -n "$OLLAMA_BIN" ] && [ -x "$OLLAMA_BIN" ]; then
        echo "$OLLAMA_BIN"
        return 0
    fi
    if command -v ollama >/dev/null 2>&1; then
        command -v ollama
        return 0
    fi
    for p in \
        "$HOME/.ollama/bin/ollama" \
        "/Applications/Ollama.app/Contents/Resources/ollama" \
        "$HOME/Applications/Ollama.app/Contents/Resources/ollama" \
        "/usr/local/bin/ollama" \
        "/opt/homebrew/bin/ollama"; do
        if [ -x "$p" ]; then
            echo "$p"
            return 0
        fi
    done
    return 1
}

OLLAMA_BIN="$(find_ollama_bin)" || die "Could not find the ollama CLI. Set OLLAMA_BIN at the top of the script."
export OLLAMA_BIN

check_ollama_running() {
    local result
    result=$(curl -s --max-time 5 http://localhost:11434/api/tags 2>/dev/null)
    [ -n "$result" ]
}

ollama_model_exists() {
    local name="$1"
    curl -s --max-time 10 http://localhost:11434/api/tags 2>/dev/null | \
        jq -r '.models[]?.name // empty' | grep -qiF "$name"
}

ollama_remove_model() {
    "$OLLAMA_BIN" rm "$1" >/dev/null 2>&1
}

# Detect an MLX / safetensors model directory (config.json + *.safetensors)
is_mlx_model_dir() {
    local dir="$1" st
    [ -f "$dir/config.json" ] || return 1
    st=$(find "$dir" -maxdepth 1 -type f -name "*.safetensors" 2>/dev/null | head -n 1)
    [ -n "$st" ]
}

# Report the numeric version of the ollama CLI (e.g. "0.30.10")
ollama_cli_version() {
    "$OLLAMA_BIN" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -n 1
}

# Compare dotted versions: returns 0 if $1 >= $2
version_at_least() {
    local current="$1" required="$2"
    local cm cminor cpatch rm rminor rpatch
    [ -n "$current" ] || return 1
    cm=${current%%.*}; rm=${required%%.*}
    [ "$cm" -gt "$rm" ] && return 0
    [ "$cm" -lt "$rm" ] && return 1
    current=${current#*.}; required=${required#*.}
    cminor=${current%%.*}; rminor=${required%%.*}
    [ "$cminor" -gt "$rminor" ] && return 0
    [ "$cminor" -lt "$rminor" ] && return 1
    current=${current#*.}; required=${required#*.}
    cpatch=${current%%.*}; rpatch=${required%%.*}
    [ "${cpatch:-0}" -ge "${rpatch:-0}" ]
}

new_modelfile_content() {
    local model_path="$1"
    local adapter_path="$2"
    local quoted qadapter content

    quoted="$model_path"
    case "$model_path" in *" "*) quoted="\"$model_path\"" ;; esac
    content="FROM $quoted"

    if [ -n "$adapter_path" ]; then
        qadapter="$adapter_path"
        case "$adapter_path" in *" "*) qadapter="\"$adapter_path\"" ;; esac
        content="$content
ADAPTER $qadapter"
    fi

    echo "$content"
}

find_manifest_for_model() {
    local model_name="$1"
    local dir="$OLLAMA_MANIFESTS_DIR/library/$model_name"
    if [ -d "$dir" ]; then
        find "$dir" -type f | sort | head -n 1
        return 0
    fi
    find "$OLLAMA_MANIFESTS_DIR" -type f -path "*/$model_name/*" | sort | head -n 1
}

get_model_blob_from_manifest() {
    local model_name="$1"
    local manifest manifest_json blob_name blob_path
    local digest

    echo "    Searching for model manifest for: $model_name"
    manifest=$(find_manifest_for_model "$model_name")
    if [ -z "$manifest" ]; then
        echo "    Error: No manifest file found for model: $model_name"
        return 1
    fi
    echo "    Found manifest file: $(basename "$manifest")"

    digest=$(jq -r --arg mt "model" \
        '.layers[] | select(.mediaType | endswith($mt)) | .digest' "$manifest" 2>/dev/null | head -n 1)
    if [ -z "$digest" ]; then
        echo "    Error: No model layer found in manifest"
        return 1
    fi

    blob_name="sha256-$(echo "$digest" | sed 's/^sha256://')"
    blob_path="$OLLAMA_BLOBS_DIR/$blob_name"
    echo "    Model blob path: $blob_path"

    if [ -f "$blob_path" ]; then
        echo "    Model blob found (Size: $(du -h "$blob_path" | awk '{print $1}'))"
        echo "$blob_path"
        return 0
    fi
    echo "    Error: Model blob not found at expected path"
    return 1
}

get_adapter_blob_from_manifest() {
    local model_name="$1"
    local manifest digest blob_name blob_path

    echo "    Searching for adapter manifest for: $model_name"
    manifest=$(find_manifest_for_model "$model_name")
    if [ -z "$manifest" ]; then
        echo "    Error: No manifest file found for model: $model_name"
        return 1
    fi

    digest=$(jq -r '.layers[] | select(.mediaType | test("adapter|projector")) | .digest' "$manifest" 2>/dev/null | head -n 1)
    if [ -z "$digest" ]; then
        echo "    Error: No adapter blob found in manifest"
        return 1
    fi

    blob_name="sha256-$(echo "$digest" | sed 's/^sha256://')"
    blob_path="$OLLAMA_BLOBS_DIR/$blob_name"
    if [ -f "$blob_path" ]; then
        echo "    Adapter blob found: $blob_path (Size: $(du -h "$blob_path" | awk '{print $1}'))"
        echo "$blob_path"
        return 0
    fi
    echo "    Error: Adapter blob not found at expected path"
    return 1
}

replace_blob_with_symlink() {
    local blob_path="$1"
    local lm_studio_model_path="$2"

    if [ ! -f "$blob_path" ]; then
        echo "    Error: Blob file not found at $blob_path"
        return 1
    fi
    if [ ! -f "$lm_studio_model_path" ]; then
        echo "    Error: LM Studio model not found at $lm_studio_model_path"
        return 1
    fi

    if [ -L "$blob_path" ]; then
        echo "    Blob is already a symbolic link, skipping"
        return 0
    fi

    local blob_size lm_size
    blob_size=$(stat -f%z "$blob_path")
    lm_size=$(stat -f%z "$lm_studio_model_path")
    echo "    Blob size: $(du -h "$blob_path" | awk '{print $1}')"
    echo "    LM Studio model size: $(du -h "$lm_studio_model_path" | awk '{print $1}')"
    if [ "$blob_size" -ne "$lm_size" ]; then
        echo "    Warning: Size mismatch between blob and LM Studio model"
    fi

    echo "    Removing original blob file..."
    rm -f "$blob_path"

    echo "    Creating symbolic link..."
    echo "    $blob_path -> $lm_studio_model_path"
    ln -s "$lm_studio_model_path" "$blob_path"

    if [ ! -e "$blob_path" ]; then
        echo "    Error: Symbolic link not created"
        return 1
    fi
    if [ ! -L "$blob_path" ]; then
        echo "    Error: Created item is not a symbolic link"
        return 1
    fi
    if [ ! -e "$lm_studio_model_path" ]; then
        echo "    Error: Link target is not accessible: $lm_studio_model_path"
        return 1
    fi

    echo "    Successfully replaced blob with symbolic link"
    return 0
}

process_model() {
    local model_name="$1"
    local start="$2"
    local count="$3"
    local adapter_param="$4"
    local check_existing="$5"
    local use_variation_names="$6"
    local model_type="$7"

    echo ""
    echo "Processing model: $model_name"

    local idx model_path ollama_name variation_name
    local is_vision_model adapter_path mmproj_files gguf_dir
    local modelfile_content modelfile_path ollama_output
    local create_rc create_cmd

    for ((idx = start; idx < start + count; idx++)); do
        model_path="${model_files[$idx]}"

        if [ "$model_type" = "mlx" ]; then
            # --- MLX / safetensors model directory ---
            if ! version_at_least "$(ollama_cli_version)" "0.19.0"; then
                echo "  Error: MLX/safetensors import requires Ollama 0.19.0 or newer (found $(ollama_cli_version))."
                continue
            fi

            ollama_name="$model_name"
            echo "  Processing MLX model directory: $model_path as Ollama model: $ollama_name"

            if [ "$check_existing" -eq 1 ] && ollama_model_exists "$ollama_name"; then
                echo "  Model already exists in Ollama: $ollama_name"
                continue
            fi

            is_vision_model=0
            adapter_path=""
            modelfile_content=$(new_modelfile_content "$model_path" "")
        else
            # --- GGUF model file ---
            if [ "$use_variation_names" -eq 1 ] && [ "$count" -gt 1 ]; then
                variation_name=$(basename "$model_path")
                variation_name="${variation_name%.gguf}"
                ollama_name="$model_name-$variation_name"
            else
                ollama_name="$model_name"
            fi

            echo "  Processing file: $(basename "$model_path") as Ollama model: $ollama_name"

            if [ "$check_existing" -eq 1 ] && ollama_model_exists "$ollama_name"; then
                echo "  Model already exists in Ollama: $ollama_name"
                continue
            fi

            is_vision_model=0
            adapter_path=""

            echo "    Checking for vision model (mmproj adapter)..."
            if [ -n "$adapter_param" ]; then
                adapter_path="$adapter_param"
                is_vision_model=1
                echo "    Using provided adapter: $adapter_path"
            else
                gguf_dir=$(dirname "$model_path")
                mmproj_files=()
                for f in "$gguf_dir"/*mmproj*.gguf; do
                    [ -f "$f" ] || continue
                    mmproj_files+=("$f")
                done
                if [ "${#mmproj_files[@]}" -gt 0 ]; then
                    is_vision_model=1
                    adapter_path="${mmproj_files[0]}"
                    echo "    Vision model detected - found adapter: $adapter_path"
                else
                    echo "    Not a vision model (no mmproj adapter found)"
                fi
            fi

            modelfile_content=$(new_modelfile_content "$model_path" "$adapter_path")
        fi

        modelfile_path="$TEMP_MODELFILE_DIR/$ollama_name-Modelfile"
        printf '%s\n' "$modelfile_content" > "$modelfile_path"

        echo "    Created Modelfile: $modelfile_path"
        echo "    Modelfile content:"
        echo "    $modelfile_content"

        if [ ! -f "$modelfile_path" ]; then
            echo "    Error: Modelfile was not created"
            continue
        fi

        if [ "$DRY_RUN" -eq 1 ]; then
            if [ "$model_type" = "mlx" ]; then
                echo "[DRY RUN] Would run: $OLLAMA_BIN create --experimental $ollama_name -f $modelfile_path"
                echo "[DRY RUN] MLX/safetensors models are stored as-is in Ollama's blob store (no symlink replacement)"
            else
                echo "[DRY RUN] Would run: $OLLAMA_BIN create $ollama_name -f $modelfile_path"
                echo "[DRY RUN] Would replace blob for $model_path"
            fi
            rm -f "$modelfile_path"
            continue
        fi

        echo "    Registering model with Ollama (this may take several minutes for large models)..."
        if [ "$model_type" = "mlx" ]; then
            create_cmd=("$OLLAMA_BIN" create --experimental "$ollama_name" -f "$modelfile_path")
        else
            create_cmd=("$OLLAMA_BIN" create "$ollama_name" -f "$modelfile_path")
        fi
        ollama_output=$("${create_cmd[@]}" 2>&1)
        create_rc=$?

        rm -f "$modelfile_path"

        if [ "$create_rc" -eq 0 ]; then
            echo "    Successfully registered model: $ollama_name"

            if [ "$model_type" = "mlx" ]; then
                echo "    Skipping blob symlink replacement for MLX/safetensors models (tensors are packed during import)."
            else
                echo "    Implementing space-saving symlink replacement..."

                local model_blob
                model_blob=$(get_model_blob_from_manifest "$ollama_name")
                if [ -n "$model_blob" ]; then
                    replace_blob_with_symlink "$model_blob" "$model_path"

                    if [ "$is_vision_model" -eq 1 ] && [ -n "$adapter_path" ]; then
                        echo "    Vision model - handling adapter blob replacement..."
                        local adapter_blob
                        adapter_blob=$(get_adapter_blob_from_manifest "$ollama_name")
                        if [ -n "$adapter_blob" ]; then
                            replace_blob_with_symlink "$adapter_blob" "$adapter_path"
                        else
                            echo "    Could not find adapter blob (adapter will use duplicate file)"
                        fi
                    fi
                else
                    echo "    Could not find model blob (model will use duplicate file)"
                fi
            fi
        else
            echo "    Error registering model: $ollama_output"
        fi

        echo "  Successfully processed: $(basename "$model_path")"
    done

    return 0
}

# --- Check if Ollama is running (first step) --------------------------------
echo ""
if ! check_ollama_running; then
    echo ""
    echo "Error: Ollama service is not running or not responding."
    echo "Please start the Ollama app before running this script."
    exit 1
fi
echo "Ollama service is running (via $OLLAMA_BIN)."

echo ""

# --- Confirm directories -----------------------------------------------------
echo "Confirming Directories:"
echo ""
echo "LM Studio Models Directory: $LMSTUDIO_MODELS_DIR"
echo "Temporary Modelfile Directory: $TEMP_MODELFILE_DIR"
echo "Ollama Blobs Directory: $OLLAMA_BLOBS_DIR"
echo "Ollama Manifests Directory: $OLLAMA_MANIFESTS_DIR"

[ -d "$LMSTUDIO_MODELS_DIR" ] || die "LM Studio Models Directory not found: $LMSTUDIO_MODELS_DIR"

if [ "$DRY_RUN" -eq 1 ]; then
    echo ""
    echo "[DRY RUN] Would create/clean temporary Modelfile directory: $TEMP_MODELFILE_DIR"
else
    if [ ! -d "$TEMP_MODELFILE_DIR" ]; then
        echo ""
        echo "Creating temporary Modelfile directory..."
        mkdir -p "$TEMP_MODELFILE_DIR" || die "Could not create $TEMP_MODELFILE_DIR"
    else
        echo ""
        echo "Cleaning up existing Modelfiles..."
        rm -f "$TEMP_MODELFILE_DIR"/*
    fi
fi

trap 'rm -rf "$TEMP_MODELFILE_DIR"' EXIT

echo ""
echo "Directories confirmed."
echo ""

# --- Explore LM Studio models directory --------------------------------------
echo "Exploring LM Studio Models Directory:"
echo ""

model_files=()
model_names=()
model_is_vision=()
model_has_variations=()
model_adapters=()
model_starts=()
model_counts=()
model_types=()

for model_dir in "$LMSTUDIO_MODELS_DIR"/*/; do
    [ -d "$model_dir" ] || continue

    dir_gguf=()
    gguf_list=$(mktemp)
    find "$model_dir" -type f -name "*.gguf" 2>/dev/null | sort > "$gguf_list"
    while IFS= read -r f; do
        dir_gguf+=("$f")
    done < "$gguf_list"
    rm -f "$gguf_list"

    model_start=${#model_files[@]}
    if [ "${#dir_gguf[@]}" -gt 0 ]; then
        # --- GGUF model ---
        adapter=""
        mmproj_files=()
        for f in "${dir_gguf[@]}"; do
            case "$(basename "$f")" in
                *mmproj*) mmproj_files+=("$f") ;;
            esac
        done
        if [ "${#mmproj_files[@]}" -gt 0 ]; then
            adapter="${mmproj_files[0]}"
        fi

        if [ -n "$adapter" ]; then
            for f in "${dir_gguf[@]}"; do
                case "$(basename "$f")" in
                    *mmproj*) ;;
                    *) model_files+=("$f") ;;
                esac
            done
            model_is_vision+=("1")
            model_has_variations+=("0")
            model_adapters+=("$adapter")
        else
            for f in "${dir_gguf[@]}"; do
                model_files+=("$f")
            done
            model_is_vision+=("0")
            if [ "${#dir_gguf[@]}" -gt 1 ]; then
                model_has_variations+=("1")
            else
                model_has_variations+=("0")
            fi
            model_adapters+=("")
        fi
        model_types+=("gguf")
    elif is_mlx_model_dir "$model_dir"; then
        # --- MLX / safetensors model (imported as a single directory) ---
        model_files+=("${model_dir%/}")
        model_is_vision+=("0")
        model_has_variations+=("0")
        model_adapters+=("")
        model_types+=("mlx")
    else
        continue
    fi

    model_names+=("$(basename "$model_dir")")
    model_starts+=("$model_start")
    model_counts+=($(( ${#model_files[@]} - model_start )))
done

# --- Display available models for selection -----------------------------------
echo ""
echo "Available LM Studio Models:"
echo ""

for ((i = 0; i < ${#model_names[@]}; i++)); do
    if [ "${model_types[$i]}" = "mlx" ]; then
        echo "[$((i + 1))] ${model_names[$i]} - MLX model (safetensors)"
    elif [ "${model_is_vision[$i]}" -eq 1 ]; then
        echo "[$((i + 1))] ${model_names[$i]} - VISION MODEL"
        for ((k = 0; k < model_counts[$i]; k++)); do
            echo "      Main model: $(basename "${model_files[$((model_starts[$i] + k))]}")"
        done
        if [ -n "${model_adapters[$i]}" ]; then
            echo "      Adapter: $(basename "${model_adapters[$i]}")"
        fi
    elif [ "${model_has_variations[$i]}" -eq 1 ]; then
        echo "[$((i + 1))] ${model_names[$i]} - ${model_counts[$i]} variations:"
        for ((k = 0; k < model_counts[$i]; k++)); do
            echo "      - $(basename "${model_files[$((model_starts[$i] + k))]}")"
        done
    else
        echo "[$((i + 1))] ${model_names[$i]} - ${model_counts[$i]} GGUF file(s)"
    fi
done

if [ "${#model_names[@]}" -eq 0 ]; then
    echo "No GGUF or MLX (safetensors) models found in: $LMSTUDIO_MODELS_DIR"
    echo "Download models in LM Studio first, or set LMSTUDIO_MODELS_DIR at the top of the script."
    exit 1
fi

echo "[0] Process all models"
echo "[x] Exit program"
echo ""
read -r -p "Enter the number of the model to process (0-${#model_names[@]}, or x to exit): " selection

if [ "$selection" = "x" ] || [ "$selection" = "X" ]; then
    echo ""
    echo "Exiting program."
    exit 0
fi

process_all=0
selected_model=-1
file_start=0
file_count=0
selected_adapter=""

if [ "$selection" = "0" ]; then
    echo ""
    echo "Processing all models..."
    process_all=1
elif [[ "$selection" =~ ^[0-9]+$ ]]; then
    selection_num=$((10#$selection))
    if [ "$selection_num" -ge 1 ] && [ "$selection_num" -le "${#model_names[@]}" ]; then
        selected_model=$((selection_num - 1))
        echo ""
        echo "Selected model: ${model_names[$selected_model]}"
    else
        echo "Invalid selection. Please enter a number between 1 and ${#model_names[@]}."
        exit 1
    fi
else
    echo "Invalid selection. Please run the script again and enter a valid number."
    exit 1
fi

# --- Build per-model processing plan -------------------------------------------
selected_models=()
if [ "$process_all" -eq 1 ]; then
    for ((i = 0; i < ${#model_names[@]}; i++)); do
        selected_models+=("$i")
    done
else
    m=$selected_model
    file_start=${model_starts[$m]}
    file_count=${model_counts[$m]}
    selected_adapter="${model_adapters[$m]}"

    if [ "${model_is_vision[$m]}" -eq 1 ]; then
        echo "  Vision model detected - will process main model and adapter together"
    elif [ "${model_has_variations[$m]}" -eq 1 ]; then
        echo ""
        echo "This model has ${model_counts[$m]} variations:"
        for ((i = 0; i < file_count; i++)); do
            echo "  [$((i + 1))] $(basename "${model_files[$((file_start + i))]}")"
        done
        echo "  [0] Process all variations"
        read -r -p "Select variation to process (0-$file_count): " var_selection

        if [[ "$var_selection" =~ ^[0-9]+$ ]]; then
            var_num=$((10#$var_selection))
            if [ "$var_num" -eq 0 ]; then
                : # keep full range
            elif [ "$var_num" -ge 1 ] && [ "$var_num" -le "$file_count" ]; then
                new_start=$((file_start + var_num - 1))
                file_start=$new_start
                file_count=1
            else
                echo "Invalid selection. Please run the script again."
                exit 1
            fi
        else
            echo "Invalid selection. Please run the script again."
            exit 1
        fi
    fi

    model_name="${model_names[$m]}"

    if ollama_model_exists "$model_name"; then
        echo "  Model already exists in Ollama: $model_name"
        read -r -p "  Do you want to re-register it? (y/n) " overwrite
        if [ "$overwrite" != "y" ] && [ "$overwrite" != "Y" ]; then
            echo "  Skipping model - already registered."
            exit 0
        fi
        echo "  Removing existing model for re-registration..."
        if [ "$DRY_RUN" -eq 1 ]; then
            echo "[DRY RUN] Would run: $OLLAMA_BIN rm $model_name"
        else
            ollama_remove_model "$model_name"
        fi
    fi

    selected_models+=("$m")
fi

# --- Process models ------------------------------------------------------------
for m in "${selected_models[@]}"; do
    use_variation_names=${model_has_variations[$m]}
    model_start=${model_starts[$m]}
    model_count=${model_counts[$m]}
    model_adapter=${model_adapters[$m]}

    if [ "$process_all" -eq 1 ]; then
        process_model "${model_names[$m]}" "$model_start" "$model_count" "$model_adapter" 1 "$use_variation_names" "${model_types[$m]}"
    else
        if [ "$file_count" -lt "$model_count" ]; then
            use_variation_names=1
        fi
        process_model "${model_names[$m]}" "$file_start" "$file_count" "$selected_adapter" 0 "$use_variation_names" "${model_types[$m]}"
    fi
done

# --- Clean up -------------------------------------------------------------------
if [ "$DRY_RUN" -eq 1 ]; then
    echo "[DRY RUN] Would clean up temporary Modelfile directory"
else
    echo ""
    echo "Cleaning up temporary Modelfile directory..."
    rm -rf "$TEMP_MODELFILE_DIR"
fi

echo ""
echo "*********************"
echo "LM Studio to Ollama complete."
echo "You can now use LM Studio models in Ollama with the following command:"
echo "  ollama run <model-name>"
echo "For example: ollama run llama3.1"
echo "*********************"
