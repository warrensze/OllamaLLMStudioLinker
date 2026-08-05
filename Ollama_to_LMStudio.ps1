LMStudio_to_Ollama
Copyright (C) 2026  Sze Academy

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program.  If not, see <http://www.gnu.org/licenses/>.

# Ollama to LM Studio
# This script creates symbolic links from Ollama models to LM Studio

# Modify any of the variables in the script
# Run the script as an administrator

# Define the directory variables
$manifest_dir = "D:\AIModels\OllamaModels\manifests\registry.ollama.ai"
$blob_dir = "D:\AIModels\OllamaModels\blobs"
$publicModels_dir = "D:\AIModels\LLMStudioModels\lmstudio-community\"

# Print the base directories to confirm the variables
Write-Host ""
Write-Host "Confirming Directories:"
Write-Host ""
Write-Host "Manifest Directory: $manifest_dir"
Write-Host "Blob Directory: $blob_dir"
Write-Host "LLMStudio Models Directory: $publicModels_dir"


# Check if the $publicmodels\lmstudio directory already exists, and delete it if so
#if (Test-Path $publicModels_dir) {
#    Write-Host ""
#    Remove-Item -Path $publicModels_dir -Recurse -Force
#    Write-Host "Ollm Bridge Directory Reset."
#}

if (Test-Path $publicModels_dir) {
    Write-Host ""
    Write-Host "LLMStudio Models Directory Confirmed."
} else {
    New-Item -Type Directory -Path $publicModels_dir
    Write-Host ""
    Write-Host "LLMStudio Models Directory Created."
}


# Explore the manifest directory and record the manifest file locations
Write-Host ""
Write-Host "Exploring Manifest Directory:"
Write-Host ""
$files = Get-ChildItem -Path $manifest_dir -Recurse -Force | Where-Object {$_.PSIsContainer -eq $false}
$manifestLocations = @()

foreach ($file in $files) {
    $path = "$($file.DirectoryName)\$($file.Name)"
    $manifestLocations += $path
}

Write-Host ""
Write-Host "Found $($manifestLocations.Count) manifest files"

# Collect model information
$modelList = @()
foreach ($manifest in $manifestLocations) {
    try {
        $json = Get-Content -Path $manifest
        $obj = ConvertFrom-Json -InputObject $json

        # Check if the digest is a child of "config"
        if ($obj.config.digest) {
            # Replace "sha256:" with "sha256-" in the config digest
            $modelConfig = "$blob_dir\$('sha256-' + $($obj.config.digest.Replace('sha256:', '')))"
        }

        foreach ($layer in $obj.layers) {
            # If mediaType ends in "model", build $modelfile
            if ($layer.mediaType -like "*model") {
                # Replace "sha256:" with "sha256-" in the model digest
                $modelFile = "$blob_dir\$('sha256-' + $($layer.digest.Replace('sha256:', '')))"
            }
               
            # If mediaType ends in "template", build $modelTemplate
            if ($layer.mediaType -like "*template") {
                # Replace "sha256:" with "sha256-" in the template digest
                $modelTemplate = "$blob_dir\$('sha256-' + $($layer.digest.Replace('sha256:', '')))"
            }
               
            # If mediaType ends in "params", build $modelParams
            if ($layer.mediaType -like "*params") {
                # Replace "sha256:" with "sha256-" in the parameter digest
                $modelParams = "$blob_dir\$('sha256-' + $($layer.digest.Replace('sha256:', '')))"
            }
        }

        # Extract variables from $modelConfig
        $modelConfigObj = ConvertFrom-Json (Get-Content -Path $modelConfig)

        $modelQuant = $modelConfigObj.'file_type'
        $modelExt = $modelConfigObj.'model_format'
        $modelTrainedOn = $modelConfigObj.'model_type'

        # Get the parent directory of $manifest
        $parentDir = Split-Path -Path $manifest -Parent

        # Set the $modelName variable to the name of the directory
        $modelName = (Get-Item -Path $parentDir).Name

        $modelList += @{
            Name = $modelName
            Quant = $modelQuant
            Ext = $modelExt
            TrainedOn = $modelTrainedOn
            ModelFile = $modelFile
            Manifest = $manifest
            ModelConfig = $modelConfig
        }
    }
    catch {
        Write-Host "Error processing manifest ${manifest}: $_"
    }
}

# Display available models for selection
Write-Host ""
Write-Host "Available Ollama Models:"
Write-Host ""

$count = 1
foreach ($model in $modelList) {
    Write-Host "[$count] $($model.Name) - $($model.Quant) - $($model.TrainedOn)"
    $count++
}

Write-Host ""
Write-Host "[0] Process all models"
Write-Host "[x] Exit program"
Write-Host ""

$selection = Read-Host "Enter the number of the model to process (0-$($modelList.Count), or x to exit)"

# Process selection
if ($selection -eq "x" -or $selection -eq "X") {
    Write-Host "Exiting program."
    exit 0
}
elseif ($selection -eq "0") {
    Write-Host "Processing all models..."
    $modelsToProcess = $modelList
}
elseif ($selection -match "^\d+$") {
    $selectionNum = [int]$selection
    if ($selectionNum -ge 1 -and $selectionNum -le $modelList.Count) {
        $modelsToProcess = @($modelList[$selectionNum - 1])
        Write-Host "Processing selected model: $($modelsToProcess[0].Name)"
    } else {
        Write-Host "Invalid selection. Please run the script again and enter a valid number."
        exit 1
    }
} else {
    Write-Host "Invalid selection. Please run the script again and enter a valid number."
    exit 1
}

# Process selected models
foreach ($model in $modelsToProcess) {
    $modelName = $model.Name
    $modelQuant = $model.Quant
    $modelExt = $model.Ext
    $modelTrainedOn = $model.TrainedOn
    $modelFile = $model.ModelFile
    $modelConfig = $model.ModelConfig

    Write-Host ""
    Write-Host "Processing model: $modelName"
    Write-Host "Quant: $modelQuant"
    Write-Host "Extension: $modelExt"
    Write-Host "Number of Parameters: $modelTrainedOn"
    Write-Host "Model file: $modelFile"
    Write-Host "Symbolic link path: $publicModels_dir\$modelName\$($modelName)-$($modelTrainedOn)-$($modelQuant).$($modelExt)"

    # Check if the subdirectory exists and create it if necessary
    if (-not (Test-Path -Path "$publicModels_dir\$modelName")) {
        Write-Host ""
        Write-Host "Creating $modelName directory..."
        New-Item -Type Directory -Path "$publicModels_dir\$modelName"

        # Create the symbolic link
        Write-Host ""
        Write-Host "Creating symbolic link for $modelFile..."
        New-Item -ItemType SymbolicLink -Path "$publicModels_dir\$modelName\$($modelName)-$($modelTrainedOn)-$($modelQuant).$($modelExt)" -Value $modelFile
    } else {
        Write-Host "Found existing model directory. Checking if existing link exists."
        if (-not (Test-Path -Path "$publicModels_dir\$modelName\$($modelName)-$($modelTrainedOn)-$($modelQuant).$($modelExt)")) {
            # Create the symbolic link
            Write-Host ""
            Write-Host "Creating symbolic link for $modelFile..."
            New-Item -ItemType SymbolicLink -Path "$publicModels_dir\$modelName\$($modelName)-$($modelTrainedOn)-$($modelQuant).$($modelExt)" -Value $modelFile
        } else {
            Write-Host "Found existing symbolic link. Skipping."
        }
    }
}

Write-Host ""
Write-Host ""
Write-Host "*********************"
Write-Host "Ollama to LM Studio complete."
Write-Host "Set the Models Directory in LMStudio to $publicModels_dir"
Write-Host "*********************" 
