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


# LM Studio to Ollama 
# This script creates Symbolic Links for LM Studio models and registers them with Ollama

# Modify any of the variables in the script
# Run the script as an administrator

# Define the directory variables
$lmstudio_models_dir = "D:\AIModels\LLMStudioModels\lmstudio-community"
$ollama_blobs_dir = "D:\AIModels\OllamaModels\blobs"
$ollama_manifests_dir = "D:\AIModels\OllamaModels\manifests\registry.ollama.ai"
$temp_modelfile_dir = "D:\AIModels\Ollm-SymLink\temp_modelfiles"

# Function to check if Ollama service is running
function Test-OllamaService {
    try {
        Write-Host "Checking if Ollama service is running..."
        
        # Use a simple timeout approach with job
        $job = Start-Job -ScriptBlock {
            $result = & ollama list 2>&1
            return @{
                Success = ($LASTEXITCODE -eq 0)
                Output = $result
            }
        }
        
        # Wait for job with timeout
        $timeout = 10
        $completed = $job | Wait-Job -Timeout $timeout
        
        if ($completed) {
            $result = Receive-Job -Job $job
            Remove-Job -Job $job
            
            if ($result.Success) {
                Write-Host "Ollama service is running."
                return $true
            } else {
                Write-Host "Error: Ollama service is not running or not responding."
                Write-Host "Please start Ollama service before running this script."
                return $false
            }
        } else {
            # Job timed out
            Remove-Job -Job $job -Force
            Write-Host "Error: Ollama service check timed out after $timeout seconds."
            Write-Host "Ollama service may not be running or is not responding."
            Write-Host "Please start Ollama service before running this script."
            return $false
        }
    }
    catch {
        Write-Host "Error: Ollama service is not running or not installed."
        Write-Host "Please start Ollama service before running this script."
        return $false
    }
}

# Check if Ollama service is running (first step)
Write-Host ""
if (-not (Test-OllamaService)) {
    Write-Host ""
    Write-Host "Script terminated. Please start Ollama service and try again."
    exit 1
}

Write-Host ""

# Print the base directories to confirm the variables
Write-Host "Confirming Directories:"
Write-Host ""
Write-Host "LM Studio Models Directory: $lmstudio_models_dir"
Write-Host "Temporary Modelfile Directory: $temp_modelfile_dir"
Write-Host "Ollama Blobs Directory: $ollama_blobs_dir"
Write-Host "Ollama Manifests Directory: $ollama_manifests_dir"

# Check if directories exist
if (-not (Test-Path $lmstudio_models_dir)) {
    Write-Host ""
    Write-Host "Error: LM Studio Models Directory not found: $lmstudio_models_dir"
    exit 1
}

# Create temporary directory for Modelfiles
if (-not (Test-Path $temp_modelfile_dir)) {
    Write-Host ""
    Write-Host "Creating temporary Modelfile directory..."
    New-Item -Type Directory -Path $temp_modelfile_dir -Force
} else {
    # Clean up existing Modelfiles
    Write-Host ""
    Write-Host "Cleaning up existing Modelfiles..."
    Remove-Item -Path "$temp_modelfile_dir\*" -Force
}

Write-Host ""
Write-Host "Directories confirmed."
Write-Host ""

# Function to create Modelfile content
function New-ModelfileContent {
    param (
        [string]$modelPath,
        [string]$adapterPath = $null
    )
    
    # Convert Windows backslashes to forward slashes for Ollama
    $normalizedPath = $modelPath -replace "\\", "/"
    
    # Handle paths with spaces by wrapping in quotes
    if ($normalizedPath -match " ") {
        $quotedPath = "`"$normalizedPath`""
    } else {
        $quotedPath = $normalizedPath
    }
    
    $modelfileContent = "FROM $quotedPath"
    
    # Add ADAPTER line if this is a vision model
    if ($adapterPath) {
        $normalizedAdapterPath = $adapterPath -replace "\\", "/"
        if ($normalizedAdapterPath -match " ") {
            $quotedAdapterPath = "`"$normalizedAdapterPath`""
        } else {
            $quotedAdapterPath = $normalizedAdapterPath
        }
        $modelfileContent += "`nADAPTER $quotedAdapterPath"
    }
    
    return $modelfileContent
}

# Function to detect if a model is a vision model
function Test-VisionModel {
    param (
        [string]$modelDirectory
    )
    
    # Look for mmproj files in the same directory
    $mmprojFiles = Get-ChildItem -Path $modelDirectory -Filter "*mmproj*.gguf"
    
    return ($mmprojFiles.Count -gt 0)
}

# Function to find the mmproj adapter file for a vision model
function Get-AdapterFile {
    param (
        [string]$modelDirectory
    )
    
    # Look for mmproj files in the same directory
    $mmprojFiles = Get-ChildItem -Path $modelDirectory -Filter "*mmproj*.gguf"
    
    if ($mmprojFiles.Count -gt 0) {
        return $mmprojFiles[0].FullName
    }
    
    return $null
}

# Function to show progress indicator during long operations
function Show-ProgressIndicator {
    param (
        [string]$message
    )
    
    Write-Host "    $message"
    Write-Host "    Processing... (this may take several minutes, please wait)"
    
    # Start a background job to show periodic progress updates
    $progressJob = Start-Job -ScriptBlock {
        $spinner = @('|', '/', '-', '\')
        $i = 0
        while ($true) {
            Write-Host "`r    Processing... $($spinner[$i % 4]) Elapsed: $((Get-Date) - $startTime).ToString('mm\:ss')" -NoNewline
            $i++
            Start-Sleep -Seconds 1
        }
    } -ArgumentList @{ startTime = Get-Date }
    
    return $progressJob
}

# Function to stop progress indicator
function Stop-ProgressIndicator {
    param (
        [System.Management.Automation.Job]$progressJob
    )
    
    if ($progressJob) {
        Stop-Job -Id $progressJob.Id
        Remove-Job -Id $progressJob.Id -Force
        Write-Host "`r    Processing... Complete                    "
    }
}

# Function to process a single model
function Process-Model {
    param (
        [string]$modelName,
        [System.IO.FileInfo[]]$ggufFiles,
        [bool]$checkExisting = $true,
        [bool]$useVariationNames = $false,
        [System.IO.FileInfo]$adapterFile = $null
    )
    
    Write-Host ""
    Write-Host "Processing model: $modelName"
    
    # Process each GGUF file for this model
    foreach ($ggufFile in $ggufFiles) {
        # Determine the Ollama model name
        if ($useVariationNames -and $ggufFiles.Count -gt 1) {
            # Use variation-specific name when processing individual variations
            $variationName = $ggufFile.Name -replace "\.gguf$", ""
            $ollamaModelName = "$modelName-$variationName"
        } else {
            # Use base model name
            $ollamaModelName = $modelName
        }
        
        Write-Host "  Processing file: $($ggufFile.Name) as Ollama model: $ollamaModelName"
        
        # Check if model already exists in Ollama
        if ($checkExisting -and (Test-OllamaModelExists -modelName $ollamaModelName)) {
            Write-Host "  Model already exists in Ollama: $ollamaModelName"
            continue
        }
        
        # Use provided adapter file if available, otherwise detect
        $adapterPath = $null
        $isVisionModel = $false
        
        Write-Host "    Checking for vision model (mmproj adapter)..."
        
        if ($adapterFile) {
            $adapterPath = $adapterFile.FullName
            $isVisionModel = $true
            Write-Host "    Using provided adapter: $adapterPath"
        } else {
            # Check if this is a vision model (has mmproj adapter)
            $isVisionModel = Test-VisionModel -modelDirectory $ggufFile.DirectoryName
            Write-Host "    Vision model detection result: $isVisionModel"
            
            if ($isVisionModel) {
                Write-Host "    Vision model detected - looking for adapter file..."
                $adapterPath = Get-AdapterFile -modelDirectory $ggufFile.DirectoryName
                if ($adapterPath) {
                    Write-Host "    Found adapter: $adapterPath"
                } else {
                    Write-Host "    Warning: Vision model but no adapter file found"
                }
            } else {
                Write-Host "    Not a vision model (no mmproj adapter found)"
            }
        }
        
        # Create Modelfile content
        $modelfileContent = New-ModelfileContent -modelPath $ggufFile.FullName -adapterPath $adapterPath
        
        # Save Modelfile to temporary directory with proper line endings
        $modelfilePath = Join-Path $temp_modelfile_dir "$ollamaModelName-Modelfile"
        $modelfileContent | Out-File -FilePath $modelfilePath -Encoding UTF8
        
        Write-Host "    Created Modelfile: $modelfilePath"
        Write-Host "    Modelfile content:"
        Write-Host "    $modelfileContent"
        
        # Verify the Modelfile was created correctly
        if (-not (Test-Path $modelfilePath)) {
            Write-Host "    Error: Modelfile was not created"
            continue
        }
        
        $savedContent = Get-Content -Path $modelfilePath -Raw
        Write-Host "    Saved Modelfile content: $savedContent"
        Write-Host "    Modelfile file size: $((Get-Item $modelfilePath).Length) bytes"
        
        # Register model with Ollama
        Write-Host "    Registering model with Ollama..."
        $ollamaCommand = "ollama create $ollamaModelName -f $modelfilePath"
        Write-Host "    Full command: $ollamaCommand"
        $progressJob = Show-ProgressIndicator -message "Creating model in Ollama (this may take several minutes for large models)"
        
        try {
            $ollamaOutput = ollama create $ollamaModelName -f $modelfilePath 2>&1
            
            Stop-ProgressIndicator -progressJob $progressJob
            
            if ($LASTEXITCODE -eq 0) {
                Write-Host "    Successfully registered model: $ollamaModelName"
                
                # Space-saving: Replace Ollama blob with symbolic link
                Write-Host "    Implementing space-saving symlink replacement..."
                $modelBlob = Get-ModelBlobFromManifest -modelName $ollamaModelName -manifestDir $ollama_manifests_dir -blobsDir $ollama_blobs_dir
                
                if ($modelBlob) {
                    Write-Host "    Found model blob: $modelBlob"
                    $symlinkSuccess = Replace-BlobWithSymlink -blobPath $modelBlob -lmStudioModelPath $ggufFile.FullName
                    
                    if ($symlinkSuccess) {
                        Write-Host "    Space-saving symlink replacement successful"
                    } else {
                        Write-Host "    Space-saving symlink replacement failed (model will use duplicate file)"
                    }
                    
                    # Handle vision model adapter blob replacement
                    if ($isVisionModel -and $adapterPath) {
                        Write-Host "    Vision model - handling adapter blob replacement..."
                        Write-Host "    Adapter path: $adapterPath"
                        
                        # Get all model blobs from manifest for this model
                        $allModelBlobs = Get-AllModelBlobsFromManifest -modelName $ollamaModelName -manifestDir $ollama_manifests_dir -blobsDir $ollama_blobs_dir
                        
                        if ($allModelBlobs) {
                            Write-Host "    Found $($allModelBlobs.Count) model blobs in manifest"
                            
                            # Find the adapter blob by looking for adapter/projector media type
                            $adapterBlob = $allModelBlobs | Where-Object { $_.IsAdapter }
                            
                            if ($adapterBlob) {
                                Write-Host "    Found adapter blob in manifest: $($adapterBlob.Name)"
                                Write-Host "    Adapter media type: $($adapterBlob.MediaType)"
                                
                                # Verify adapter file exists
                                if (-not (Test-Path $adapterPath)) {
                                    Write-Host "    Error: Adapter file not found at $adapterPath"
                                } else {
                                    $adapterSymlinkSuccess = Replace-BlobWithSymlink -blobPath $adapterBlob.Path -lmStudioModelPath $adapterPath
                                    
                                    if ($adapterSymlinkSuccess) {
                                        Write-Host "    Adapter blob symlink replacement successful"
                                    } else {
                                        Write-Host "    Adapter blob symlink replacement failed (adapter will use duplicate file)"
                                    }
                                }
                            } else {
                                Write-Host "    No adapter blob found in manifest (no layer with adapter/projector media type)"
                                Write-Host "    Listing all blobs found:"
                                foreach ($blob in $allModelBlobs) {
                                    Write-Host "      $($blob.Name) - MediaType: $($blob.MediaType) - Size: $([math]::Round($blob.Size / 1GB, 2)) GB"
                                }
                            }
                        } else {
                            Write-Host "    Could not find any model blobs in manifest"
                        }
                    }
                } else {
                    Write-Host "    Could not find model blob (model will use duplicate file)"
                }
            } else {
                Write-Host "    Error registering model: $ollamaOutput"
            }
        }
        catch {
            Stop-ProgressIndicator -progressJob $progressJob
            Write-Host "    Error running ollama create: $_"
        }
        
        # Clean up Modelfile
        Remove-Item -Path $modelfilePath -Force
        
        Write-Host "  Successfully processed: $($ggufFile.Name)"
    }
    
    return $true
}

# Function to check if model already exists in Ollama
function Test-OllamaModelExists {
    param (
        [string]$modelName
    )
    
    try {
        $result = ollama list
        if ($result -match $modelName) {
            return $true
        }
        return $false
    }
    catch {
        return $false
    }
}

# Function to remove model from Ollama
function Remove-OllamaModel {
    param (
        [string]$modelName
    )
    
    try {
        $ollamaOutput = ollama rm $modelName 2>&1
        
        if ($LASTEXITCODE -eq 0) {
            Write-Host "Successfully removed model: $modelName"
            return $true
        } else {
            Write-Host "Error removing model: $ollamaOutput"
            return $false
        }
    }
    catch {
        Write-Host "Error running ollama rm: $_"
        return $false
    }
}

# Function to find model blob from Ollama manifest
function Get-ModelBlobFromManifest {
    param (
        [string]$modelName,
        [string]$manifestDir,
        [string]$blobsDir
    )
    
    try {
        Write-Host "    Searching for model manifest for: $modelName"
        
        # Find the manifest file for the model
        $modelManifestPath = Join-Path $manifestDir "library\$modelName"
        
        if (-not (Test-Path $modelManifestPath)) {
            Write-Host "    Error: Model manifest directory not found: $modelManifestPath"
            return $null
        }
        
        # Get the manifest file (could be named various things like version numbers)
        $manifestFiles = Get-ChildItem -Path $modelManifestPath -File
        
        if ($manifestFiles.Count -eq 0) {
            Write-Host "    Error: No manifest files found in directory"
            return $null
        }
        
        # Use the first manifest file found
        $manifestFile = $manifestFiles[0]
        Write-Host "    Found manifest file: $($manifestFile.Name)"
        
        # Parse the manifest JSON
        $manifestJson = Get-Content -Path $manifestFile.FullName -Raw
        $manifestObj = ConvertFrom-Json -InputObject $manifestJson
        
        # Find the model layer (mediaType ending in "model")
        $modelDigest = $null
        foreach ($layer in $manifestObj.layers) {
            if ($layer.mediaType -like "*model") {
                $modelDigest = $layer.digest
                Write-Host "    Found model layer with digest: $modelDigest"
                break
            }
        }
        
        if (-not $modelDigest) {
            Write-Host "    Error: No model layer found in manifest"
            return $null
        }
        
        # Convert digest to blob filename
        $blobName = $modelDigest -replace "sha256:", "sha256-"
        $blobPath = Join-Path $blobsDir $blobName
        
        Write-Host "    Model blob path: $blobPath"
        
        # Verify blob exists
        if (Test-Path $blobPath) {
            $blobSize = (Get-Item $blobPath).Length
            Write-Host "    Model blob found (Size: $([math]::Round($blobSize / 1GB, 2)) GB)"
            return $blobPath
        } else {
            Write-Host "    Error: Model blob not found at expected path"
            return $null
        }
    }
    catch {
        Write-Host "Error finding model blob from manifest: $_"
        return $null
    }
}

# Function to get all model blobs from Ollama manifest
function Get-AllModelBlobsFromManifest {
    param (
        [string]$modelName,
        [string]$manifestDir,
        [string]$blobsDir
    )
    
    try {
        Write-Host "    Getting all model blobs from manifest for: $modelName"
        
        # Find the manifest file for the model
        $modelManifestPath = Join-Path $manifestDir "library\$modelName"
        
        if (-not (Test-Path $modelManifestPath)) {
            Write-Host "    Error: Model manifest directory not found: $modelManifestPath"
            return $null
        }
        
        # Get the manifest file
        $manifestFiles = Get-ChildItem -Path $modelManifestPath -File
        
        if ($manifestFiles.Count -eq 0) {
            Write-Host "    Error: No manifest files found in directory"
            return $null
        }
        
        $manifestFile = $manifestFiles[0]
        Write-Host "    Found manifest file: $($manifestFile.Name)"
        
        # Parse the manifest JSON
        $manifestJson = Get-Content -Path $manifestFile.FullName -Raw
        $manifestObj = ConvertFrom-Json -InputObject $manifestJson
        
        Write-Host "    All media types found in manifest:"
        foreach ($layer in $manifestObj.layers) {
            Write-Host "      - $($layer.mediaType)"
        }
        
        # Find all model layers in the manifest
        $modelBlobs = @()
        foreach ($layer in $manifestObj.layers) {
            $blobName = $layer.digest -replace "sha256:", "sha256-"
            $blobPath = Join-Path $blobsDir $blobName
            
            if (Test-Path $blobPath) {
                $blobSize = (Get-Item $blobPath).Length
                $isAdapter = $layer.mediaType -like "*adapter*" -or $layer.mediaType -like "*projector*"
                
                $modelBlobs += @{
                    Path = $blobPath
                    Name = $blobName
                    Size = $blobSize
                    Digest = $layer.digest
                    MediaType = $layer.mediaType
                    IsAdapter = $isAdapter
                }
                
                $adapterTag = if ($isAdapter) { " [ADAPTER]" } else { "" }
                Write-Host "    Found blob: $blobName - Size: $([math]::Round($blobSize / 1GB, 2)) GB - MediaType: $($layer.mediaType)$adapterTag"
            }
        }
        
        return $modelBlobs
    }
    catch {
        Write-Host "Error getting all model blobs from manifest: $_"
        return $null
    }
}

# Function to find adapter blob from Ollama manifest for vision models
function Get-AdapterBlobFromManifest {
    param (
        [string]$modelName,
        [string]$manifestDir,
        [string]$blobsDir,
        [string]$mainBlobPath
    )
    
    try {
        Write-Host "    Searching for adapter manifest for: $modelName"
        
        # Find the manifest file for the model
        $modelManifestPath = Join-Path $manifestDir "library\$modelName"
        
        if (-not (Test-Path $modelManifestPath)) {
            Write-Host "    Error: Model manifest directory not found: $modelManifestPath"
            return $null
        }
        
        # Get the manifest file
        $manifestFiles = Get-ChildItem -Path $modelManifestPath -File
        
        if ($manifestFiles.Count -eq 0) {
            Write-Host "    Error: No manifest files found in directory"
            return $null
        }
        
        $manifestFile = $manifestFiles[0]
        
        # Parse the manifest JSON
        $manifestJson = Get-Content -Path $manifestFile.FullName -Raw
        $manifestObj = ConvertFrom-Json -InputObject $manifestJson
        
        # Get the main blob size for comparison
        $mainBlobSize = (Get-Item $mainBlobPath).Length
        Write-Host "    Main blob size: $([math]::Round($mainBlobSize / 1GB, 2)) GB"
        
        # Get all blobs in the blobs directory to find the most recently created ones
        $allBlobs = Get-ChildItem -Path $blobsDir -File | Sort-Object LastWriteTime -Descending
        $recentBlobs = $allBlobs | Where-Object { $_.LastWriteTime -gt (Get-Date).AddMinutes(-5) }
        
        Write-Host "    Found $($recentBlobs.Count) recently created blobs (within 5 minutes)"
        
        # List all recent blobs for debugging
        foreach ($recentBlob in $recentBlobs) {
            $blobSize = [math]::Round($recentBlob.Length / 1GB, 2)
            Write-Host "      $($recentBlob.Name) - Size: $blobSize GB"
        }
        
        # Find all model layers in the manifest
        $modelBlobs = @()
        foreach ($layer in $manifestObj.layers) {
            if ($layer.mediaType -like "*model") {
                $blobName = $layer.digest -replace "sha256:", "sha256-"
                $blobPath = Join-Path $blobsDir $blobName
                
                if (Test-Path $blobPath) {
                    $blobSize = (Get-Item $blobPath).Length
                    $modelBlobs += @{
                        Path = $blobPath
                        Name = $blobName
                        Size = $blobSize
                        Digest = $layer.digest
                    }
                }
            }
        }
        
        Write-Host "    Found $($modelBlobs.Count) model blobs in manifest"
        
        # Filter to only recently created blobs
        $recentModelBlobs = $modelBlobs | Where-Object { 
            $recentBlobs | Where-Object { $_.Name -eq $_.Name }
        }
        
        Write-Host "    Found $($recentModelBlobs.Count) recently created model blobs"
        
        # Identify the adapter blob (smaller than main model)
        $adapterBlob = $null
        foreach ($blob in $recentModelBlobs) {
            Write-Host "    Checking blob: $($blob.Name) - Size: $([math]::Round($blob.Size / 1GB, 2)) GB"
            
            if ($blob.Path -ne $mainBlobPath) {
                if ($blob.Size -lt $mainBlobSize) {
                    Write-Host "    This is smaller than main blob - likely adapter"
                    if (-not $adapterBlob -or $blob.Size -lt $adapterBlob.Size) {
                        $adapterBlob = $blob
                    }
                }
            }
        }
        
        if (-not $adapterBlob) {
            Write-Host "    Error: No adapter blob found in manifest"
            return $null
        }
        
        Write-Host "    Adapter blob path: $($adapterBlob.Path)"
        Write-Host "    Adapter blob size: $([math]::Round($adapterBlob.Size / 1GB, 2)) GB"
        
        return $adapterBlob.Path
    }
    catch {
        Write-Host "Error finding adapter blob from manifest: $_"
        return $null
    }
}

# Function to replace Ollama blob with symbolic link to LM Studio model
function Replace-BlobWithSymlink {
    param (
        [string]$blobPath,
        [string]$lmStudioModelPath
    )
    
    try {
        # Verify blob exists
        if (-not (Test-Path $blobPath)) {
            Write-Host "    Error: Blob file not found at $blobPath"
            return $false
        }
        
        # Verify LM Studio model exists
        if (-not (Test-Path $lmStudioModelPath)) {
            Write-Host "    Error: LM Studio model not found at $lmStudioModelPath"
            return $false
        }
        
        # Check if blob is already a symbolic link
        $blobItem = Get-Item $blobPath
        if ($blobItem.LinkType -eq "SymbolicLink") {
            Write-Host "    Blob is already a symbolic link, skipping"
            return $true
        }
        
        # Get blob size for comparison
        $blobSize = $blobItem.Length
        $lmStudioSize = (Get-Item $lmStudioModelPath).Length
        
        Write-Host "    Blob size: $([math]::Round($blobSize / 1GB, 2)) GB"
        Write-Host "    LM Studio model size: $([math]::Round($lmStudioSize / 1GB, 2)) GB"
        
        if ($blobSize -ne $lmStudioSize) {
            Write-Host "    Warning: Size mismatch between blob and LM Studio model"
        }
        
        # Remove the original blob file
        Write-Host "    Removing original blob file..."
        Remove-Item -Path $blobPath -Force
        
        # Create symbolic link
        Write-Host "    Creating symbolic link..."
        $symlinkCommand = "New-Item -ItemType SymbolicLink -Path '$blobPath' -Target '$lmStudioModelPath' -Force"
        Write-Host "    Full command: $symlinkCommand"
        New-Item -ItemType SymbolicLink -Path $blobPath -Target $lmStudioModelPath -Force
        
        # Verify the symbolic link was created
        if (-not (Test-Path $blobPath)) {
            Write-Host "    Error: Symbolic link not created"
            return $false
        }
        
        $linkItem = Get-Item $blobPath
        $linkTarget = $linkItem.Target
        Write-Host "    Symbolic link created: $blobPath -> $linkTarget"
        
        # Verify it's actually a symbolic link
        if ($linkItem.LinkType -ne "SymbolicLink") {
            Write-Host "    Error: Created item is not a symbolic link (Type: $($linkItem.LinkType))"
            return $false
        }
        
        # Verify the link target is accessible
        if (-not (Test-Path $linkTarget)) {
            Write-Host "    Error: Link target is not accessible: $linkTarget"
            return $false
        }
        
        Write-Host "    Link target is accessible and verified"
        Write-Host "    Successfully replaced blob with symbolic link"
        return $true
    }
    catch {
        Write-Host "    Error replacing blob with symbolic link: $_"
        Write-Host "    Error details: $($_.Exception.Message)"
        return $false
    }
}

# Explore LM Studio models directory
Write-Host ""
Write-Host "Exploring LM Studio Models Directory:"
Write-Host ""

$modelDirectories = Get-ChildItem -Path $lmstudio_models_dir -Directory

# Display available models for selection
Write-Host ""
Write-Host "Available LM Studio Models:"
Write-Host ""

$modelList = @()
$count = 1

foreach ($modelDir in $modelDirectories) {
    $ggufFiles = Get-ChildItem -Path $modelDir.FullName -Filter "*.gguf"
    if ($ggufFiles.Count -gt 0) {
        # Check if this is a vision model (has mmproj adapter)
        $isVisionModel = Test-VisionModel -modelDirectory $modelDir.FullName
        
        if ($isVisionModel) {
            # Vision model - group main model and adapter together
            $mainModelFiles = $ggufFiles | Where-Object { $_.Name -notlike "*mmproj*" }
            $adapterFile = $ggufFiles | Where-Object { $_.Name -like "*mmproj*" }
            
            Write-Host "[$count] $($modelDir.Name) - VISION MODEL"
            Write-Host "      Main model: $($mainModelFiles.Name)"
            if ($adapterFile) {
                Write-Host "      Adapter: $($adapterFile.Name)"
            }
            
            $modelList += @{
                Name = $modelDir.Name
                Path = $modelDir.FullName
                Files = $mainModelFiles
                AdapterFile = $adapterFile
                IsVisionModel = $true
                HasVariations = $false
            }
        }
        # Check if this is a model with variations (multiple GGUF files)
        elseif ($ggufFiles.Count -gt 1) {
            Write-Host "[$count] $($modelDir.Name) - $($ggufFiles.Count) variations:"
            foreach ($file in $ggufFiles) {
                Write-Host "      - $($file.Name)"
            }
            
            $modelList += @{
                Name = $modelDir.Name
                Path = $modelDir.FullName
                Files = $ggufFiles
                IsVisionModel = $false
                HasVariations = ($ggufFiles.Count -gt 1)
            }
        } else {
            Write-Host "[$count] $($modelDir.Name) - $($ggufFiles.Count) GGUF file(s)"
            
            $modelList += @{
                Name = $modelDir.Name
                Path = $modelDir.FullName
                Files = $ggufFiles
                IsVisionModel = $false
                HasVariations = ($ggufFiles.Count -gt 1)
            }
        }
        
        $count++
    }
}

if ($modelList.Count -eq 0) {
    Write-Host "No GGUF models found in LM Studio directory."
    exit 1
}

# Add additional options
Write-Host "[0] Process all models"
Write-Host "[x] Exit program"

# Get user selection
Write-Host ""
$selection = Read-Host "Enter the number of the model to process (0-$($modelList.Count), or x to exit)"

# Handle exit option
if ($selection -eq "x" -or $selection -eq "X") {
    Write-Host ""
    Write-Host "Exiting program."
    exit 0
}

# Handle process all option
if ($selection -eq "0") {
    Write-Host ""
    Write-Host "Processing all models..."
    $processAll = $true
}
# Handle single model selection
elseif ($selection -match "^\d+$") {
    $selectionNum = [int]$selection
    if ($selectionNum -ge 1 -and $selectionNum -le $modelList.Count) {
        $selectedModel = $modelList[$selectionNum - 1]
        Write-Host ""
        Write-Host "Selected model: $($selectedModel.Name)"
        
        # Vision models are processed as single units, no variation selection
        if ($selectedModel.IsVisionModel) {
            Write-Host "  Vision model detected - will process main model and adapter together"
            $ggufFiles = $selectedModel.Files
            $adapterFile = $selectedModel.AdapterFile
        }
        # Check if model has variations
        elseif ($selectedModel.HasVariations) {
            Write-Host ""
            Write-Host "This model has $($selectedModel.Files.Count) variations:"
            for ($i = 0; $i -lt $selectedModel.Files.Count; $i++) {
                Write-Host "  [$($i + 1)] $($selectedModel.Files[$i].Name)"
            }
            Write-Host "  [0] Process all variations"
            
            $varSelection = Read-Host "Select variation to process (0-$($selectedModel.Files.Count))"
            
            if ($varSelection -match "^\d+$") {
                $varNum = [int]$varSelection
                if ($varNum -eq 0) {
                    # Process all variations
                    $ggufFiles = $selectedModel.Files
                } elseif ($varNum -ge 1 -and $varNum -le $selectedModel.Files.Count) {
                    # Process specific variation
                    $ggufFiles = @($selectedModel.Files[$varNum - 1])
                } else {
                    Write-Host "Invalid selection. Please run the script again."
                    exit 1
                }
            } else {
                Write-Host "Invalid selection. Please run the script again."
                exit 1
            }
        } else {
            # Single variation model
            $ggufFiles = $selectedModel.Files
        }
        
        # Process only the selected model
        $modelName = $selectedModel.Name
        $processAll = $false
    } else {
        Write-Host "Invalid selection. Please enter a number between 1 and $($modelList.Count)."
        exit 1
    }
} else {
    Write-Host "Invalid selection. Please run the script again and enter a valid number."
    exit 1
}

# Process models based on selection
if ($processAll) {
    # Process all models
    foreach ($modelItem in $modelList) {
        $useVariationNames = $modelItem.HasVariations
        Process-Model -modelName $modelItem.Name -ggufFiles $modelItem.Files -checkExisting $true -useVariationNames $useVariationNames
    }
} else {
    # Process single selected model
    # Check if model already exists in Ollama and handle overwrite
    if (Test-OllamaModelExists -modelName $modelName) {
        Write-Host "  Model already exists in Ollama: $modelName"
        
        $overwrite = Read-Host "  Do you want to re-register and replace with symlink? (y/n)"
        if ($overwrite -ne "y" -and $overwrite -ne "Y") {
            Write-Host "  Skipping model - already registered."
            exit 0
        } else {
            Write-Host "  Removing existing model for re-registration..."
            Remove-OllamaModel -modelName $modelName
        }
    }
    
    # Determine if we should use variation names
    $useVariationNames = $selectedModel.HasVariations -and ($ggufFiles.Count -lt $selectedModel.Files.Count)
    
    # Pass adapter file if this is a vision model
    if ($selectedModel.IsVisionModel) {
        Process-Model -modelName $modelName -ggufFiles $ggufFiles -adapterFile $adapterFile -checkExisting $false -useVariationNames $useVariationNames
    } else {
        Process-Model -modelName $modelName -ggufFiles $ggufFiles -checkExisting $false -useVariationNames $useVariationNames
    }
}

# Clean up temporary directory
Write-Host "Cleaning up temporary Modelfile directory..."
Remove-Item -Path $temp_modelfile_dir -Recurse -Force

Write-Host ""
Write-Host "*********************"
Write-Host "LMStudio to Ollama complete."
Write-Host "You can now use LM Studio models in Ollama with the following command:"
Write-Host "  ollama run <model-name>"
Write-Host "For example: ollama run llama3.1"
Write-Host "*********************"
