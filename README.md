# Ollama/LM Studio Bridge Tools

## What is this?
This repository contains PowerShell scripts to bridge between Ollama and LM Studio, allowing you to share model files between both applications without duplication.

## Available Scripts

### Ollama_to_LMStudio.ps1
A simple tool designed to streamline the process of accessing Ollama models within LM Studio. It automatically creates directories, symbolic links, and organizes files based on the manifest information from the Ollama registry.

**How to use it:**
1. Download the script from the repository.
2. Run the script as an administrator in PowerShell (right-click > Run as administrator).
3. After completion, set your LM Studio Models Directory to whatever you set the variables in the script to.
4. If you get an error, you may need to unblock this script: `Unblock-File "D:\AIModels\Ollm-SymLink\Ollama_to_LMStudio.ps1"`

### LMStudio_to_Ollama.ps1
A tool to register LM Studio models with Ollama using Modelfiles and replace Ollama blobs with symbolic links to the original LM Studio files, saving disk space.
Ollama needs to be running as it uses the ollama create command.
As of version ollama 0.20.5, it does not support multiple files in a model like the vision and adapter model.

**Features:**
- Interactive model selection menu
- Support for models with multiple variations
- Special handling for vision models (main model + adapter)
- Creates symbolic links to avoid file duplication
- Progress indicators during model registration
- Comprehensive error handling and debugging output

**How to use it:**
1. Edit the directory variables at the top of the script to match your setup.
2. Run the script as an administrator in PowerShell.
3. Select a model from the interactive menu or process all models.
4. The script will register the model with Ollama and replace blobs with symbolic links.

## macOS Shell Scripts

The same two tools are also provided as bash scripts for macOS. No administrator rights are needed (symlinks work without elevation on macOS), and JSON is parsed with `jq` (bundled with macOS).

### Ollama_to_LMStudio.sh
Creates symbolic links from your Ollama models into your LM Studio models directory so LM Studio can see them.

**How to use it:**
1. Edit the directory variables at the top of the script to match your setup.
2. Run it from Terminal: `./Ollama_to_LMStudio.sh`
3. After completion, set your LM Studio Models Directory to whatever you set `PUBLIC_MODELS_DIR` to.

### LMStudio_to_Ollama.sh
Registers LM Studio models with Ollama using Modelfiles and replaces Ollama blobs with symbolic links to the original LM Studio files, saving disk space. Ollama must be running (start the Ollama app), as this uses the `ollama create` command. The script auto-detects the `ollama` CLI; set `OLLAMA_BIN` at the top if it isn't found.

**How to use it:**
1. Edit the directory variables at the top of the script to match your setup.
2. Run it from Terminal: `./LMStudio_to_Ollama.sh`
3. Select a model from the interactive menu or process all models.

### macOS paths
| Tool | Default location |
| --- | --- |
| Ollama models | `~/.ollama/models` (overridable via the `OLLAMA_MODELS` env var) |
| Ollama manifests | `~/.ollama/models/manifests/registry.ollama.ai` |
| Ollama blobs | `~/.ollama/models/blobs` |
| LM Studio models | `~/.lmstudio/models` (configurable in LM Studio; some versions use `~/Library/Application Support/LM Studio/models`) |

Both scripts support `--dry-run` to preview the actions without changing anything.

## Credits
* Original script was modified from Ollm Bridge -- https://github.com/Les-El/Ollm-Bridge/releases
