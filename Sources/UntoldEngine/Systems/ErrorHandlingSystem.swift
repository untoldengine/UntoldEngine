//
//  ErrorHandlingSystem.swift
//  UntoldEngine
//
// Copyright (C) Untold Engine Studios
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

import Foundation

public enum ErrorHandlingSystem: Int, Error, CustomStringConvertible {
    case pipelineStateCreationFailed = 1001
    case bufferAllocationFailed = 1002
    case renderPassDescriptorCreationFailed = 1003
    case renderPassCreationFailed = 1004
    case assetDataMissing = 1005
    case pipelineStateNulled = 1006
    case filenameNotFound = 1007
    case memoryPoolDeallocationBlocksFree = 1008
    case memoryPoolDeallocationNotEnoughMem = 1009
    case memoryPoolFailedToAllocate = 1010
    case memoryPoolNoBlocksAllocated = 1011
    case memoryPoolAssetNotInAllocation = 1012
    case memoryPoolWritingBeyondCapacity = 1013
    case memoryPoolReadingBeyongCapacity = 1014
    case entityMissing = 1016
    case textureMissing = 1017
    case iBLCreationFailed = 1018
    case kernelCreationFailed = 1019
    case shaderCreationFailed = 1020
    case textureCoordsMissing = 1021
    case iblMipMapBlitCreationFailed = 1022
    case iblPreFilterCreationFailed = 1023
    case iblSpecMipMapCreationFailed = 1024
    case iblSpecMipMapBlitCreationFailed = 1025
    case iblMipMapCreationFailed = 1026
    case normalTextureMissing = 1027
    case noPhysicsComponent = 1028
    case noKineticComponent = 1029
    case noRenderComponent = 1030
    case noLocalTransformComponent = 1031
    case noSkeletonComponent = 1032
    case noAnimationComponent = 1033
    case noAnimationBind = 1034
    case jointBufferFailed = 1035
    case noSkeletonPose = 1036
    case jointBindFailed = 1037
    case assetHasNoAnimation = 1038
    case fileTypeNotSupported = 1039
    case noentitiesinscene = 1040
    case componentNotFound = 1041
    case failedToGetComponentPointer = 1042
    case valueisNaN = 1043
    case textureFailedLoading = 1044
    case noWorldTransformComponent = 1045
    case noScenegraphComponent = 1046
    case failedToConvertImageToTexture = 1047
    case noInEditorComponent = 1048
    case noLightComponent = 1049
    case noActiveCamera = 1050
    case noGameCamera = 1051
    case noSceneCamera = 1052
    case invalidTextureData = 1053
    case unrecognizedTextureFormat = 1054
    case unsupportedCompressedFormat = 1055
    case noMeshAssigned = 1056
    case noAnimationClip = 1057
    case invalidDeltaTime = 1058
    case noDirLightComponent = 1059
    case noPointLightComponent = 1060
    case noSpotLightComponent = 1061
    case noAreaLightComponent = 1062
    case metalLibraryNotFound = 1063
    case metalDeviceNotFound = 1064
    case noGaussianComponent = 1065
    case missingCameraWaypoints = 1066
    case tileLODTagRegistrationFailed = 1067
    case hlodTagRegistrationFailed = 1068
    case coldRehydrationFailed = 1069
    case coldRehydrationRegistryNotRestored = 1070
    case textureStreamingCommandQueueFailed = 1071
    case textureStreamingNotConfigured = 1072
    case meshCreationFailed = 1073
    case assetFileNotFound = 1074
    case assetLoadFailed = 1075
    case meshStreamingFailed = 1076
    case noLODLevels = 1077
    case lodReloadFailed = 1078
    case hlodLoadFailed = 1079
    case tileLODLoadFailed = 1080
    case tileStreamingParseFailed = 1081
    case remoteAssetDownloadFailed = 1082
    case cacheDirectoryCreationFailed = 1083
    case assetAdmissionRejected = 1084
    case manifestNotFound = 1085
    case manifestDecodeFailed = 1086
    case assetIsAnimationOnly = 1087
    case physicsPoseJointCountMismatch = 1088
    case animationClipNoMatchingJoints = 1089
    case noTextComponent = 1090
    case fontAssetNotFound = 1091
    case fontMetricsDecodeFailed = 1092
    case noImageComponent = 1093
    case imageAssetNotFound = 1094
    case noButtonComponent = 1095
    case noJoystickComponent = 1096

    public var description: String {
        switch self {
        case .pipelineStateCreationFailed:
            return "Failed to create pipeline state."
        case .bufferAllocationFailed:
            return "Buffer allocation failed."
        case .renderPassDescriptorCreationFailed:
            return "Failed to created render pass descriptor."
        case .renderPassCreationFailed:
            return "Failed to create render pass."
        case .assetDataMissing:
            return "Asset data missing for Entity ID:"
        case .pipelineStateNulled:
            return "Pipeline State is null"
        case .filenameNotFound:
            return "Filename not found"
        case .memoryPoolDeallocationBlocksFree:
            return "Deallocation Failed: Block already free"
        case .memoryPoolDeallocationNotEnoughMem:
            return "Allocation Failed: Not enough blocks available"
        case .memoryPoolFailedToAllocate:
            return "Failed to find continuous blocks for Asset"
        case .memoryPoolNoBlocksAllocated:
            return "No blocks allocated for Asset"
        case .memoryPoolAssetNotInAllocation:
            return "Asset not found in allocations"
        case .memoryPoolWritingBeyondCapacity:
            return "Writing beyond the buffer's capacity"
        case .memoryPoolReadingBeyongCapacity:
            return "Reading beyond the buffer's capacity"
        case .entityMissing:
            return "Entity is missing or does not exist"
        case .textureMissing:
            return "Texture was not found in the file"
        case .iBLCreationFailed:
            return "IBL pre-filters unable to be created"
        case .kernelCreationFailed:
            return "Compute Kernel functions were not found"
        case .shaderCreationFailed:
            return "Shaders functions were not found"
        case .textureCoordsMissing:
            return "Texture coordinates missing"
        case .iblMipMapBlitCreationFailed:
            return "IBL Mip Map Blit failed"
        case .iblPreFilterCreationFailed:
            return "IBL Pre-Filters Generation failed"
        case .iblSpecMipMapCreationFailed:
            return "IBL Specular Mip Map Generation failed"
        case .iblSpecMipMapBlitCreationFailed:
            return "IBL Specular Mip Map Blit Failed"
        case .iblMipMapCreationFailed:
            return "IBL Mip Map Generation failed"
        case .normalTextureMissing:
            return "Normal Texture is missing"
        case .noPhysicsComponent:
            return "Does not have a Physics component."
        case .noKineticComponent:
            return "Does not have a Kinetic component."
        case .noLocalTransformComponent:
            return "Does not have a Local Transform component"
        case .noRenderComponent:
            return "Does not have a Render component"
        case .noSkeletonComponent:
            return "Does not have a Skeleton component"
        case .noAnimationComponent:
            return "Does not have an Animation component."
        case .noAnimationBind:
            return "Missing animation bind component or skeleton."
        case .jointBufferFailed:
            return "Failed to create joint transforms buffer."
        case .noSkeletonPose:
            return "Skeleton pose is unavailable."
        case .jointBindFailed:
            return "Failed to bind joint transforms buffer."
        case .assetHasNoAnimation:
            return "Asset file has no animations"
        case .fileTypeNotSupported:
            return "File type not supported at this moment"
        case .noentitiesinscene:
            return "No entities in the scene"
        case .componentNotFound:
            return "Component pool for type could not be found"
        case .failedToGetComponentPointer:
            return "Failed to get component pointer"
        case .valueisNaN:
            return "value is NaN"
        case .textureFailedLoading:
            return "Failed to load texture"
        case .noWorldTransformComponent:
            return "Does not have a World Transform component"
        case .noScenegraphComponent:
            return "Does not have a scenegraph component"
        case .failedToConvertImageToTexture:
            return "Unable to convert image to texture"
        case .noInEditorComponent:
            return "Does not have an InEditor component"
        case .noLightComponent:
            return "Does not have a Light component"
        case .noActiveCamera:
            return "Active camera is invalid"
        case .noGameCamera:
            return "Game camera is missing. Add an entity and add a Camera component to it."
        case .noSceneCamera:
            return "Scene camera is missing"
        case .invalidTextureData:
            return "Invalid texture data"
        case .unrecognizedTextureFormat:
            return "Unrecognized file format"
        case .unsupportedCompressedFormat:
            return "Unsupported compressed format"
        case .noMeshAssigned:
            return "No mesh has been assigned for"
        case .noAnimationClip:
            return "Animation clip with name exists for"
        case .invalidDeltaTime:
            return "deltaTime is zero or negative, skipping movement for entity"
        case .noDirLightComponent:
            return "Does not have a Directional Light Component"
        case .noPointLightComponent:
            return "Does not have a Point Light Component"
        case .noSpotLightComponent:
            return "Does not have a Spot Light Component"
        case .noAreaLightComponent:
            return "Does not have a Area Light Component"
        case .metalLibraryNotFound:
            return "Metal library not found"
        case .metalDeviceNotFound:
            return "Metal Device not found"
        case .noGaussianComponent:
            return "Gaussian Component missing"
        case .missingCameraWaypoints:
            return "Camera has no waypoints"
        case .tileLODTagRegistrationFailed:
            return "Failed to register TileLODTagComponent for render descendant"
        case .hlodTagRegistrationFailed:
            return "Failed to register TileLODTagComponent for HLOD render descendant"
        case .coldRehydrationFailed:
            return "Cold rehydration failed — disk parse or URL resolution error"
        case .coldRehydrationRegistryNotRestored:
            return "Rehydration succeeded but CPU mesh entry missing — registry not restored"
        case .textureStreamingCommandQueueFailed:
            return "Failed to create MTLCommandQueue — texture resampling will be unavailable"
        case .textureStreamingNotConfigured:
            return "Metal resources not ready — call configure(device:) during engine init"
        case .meshCreationFailed:
            return "Failed to create MTKMesh"
        case .assetFileNotFound:
            return "Asset file not found"
        case .assetLoadFailed:
            return "Failed to load asset"
        case .meshStreamingFailed:
            return "Failed to stream mesh"
        case .noLODLevels:
            return "LOD entity has no LOD levels with URLs configured"
        case .lodReloadFailed:
            return "Failed to reload any LOD levels"
        case .hlodLoadFailed:
            return "HLOD failed to load"
        case .tileLODLoadFailed:
            return "Tile LOD level failed to load"
        case .tileStreamingParseFailed:
            return "Tile failed to parse"
        case .remoteAssetDownloadFailed:
            return "Remote asset download failed"
        case .cacheDirectoryCreationFailed:
            return "Could not create asset cache directory"
        case .assetAdmissionRejected:
            return "Asset rejected — too large to parse safely on this device"
        case .manifestNotFound:
            return "Scene manifest not found"
        case .manifestDecodeFailed:
            return "Failed to decode scene manifest — check JSON format"
        case .assetIsAnimationOnly:
            return "This is a .untoldanim animation clip, not a mesh — use setEntityAnimations instead of setEntityMeshAsync"
        case .physicsPoseJointCountMismatch:
            return "Physics pose joint count does not match the skeleton"
        case .animationClipNoMatchingJoints:
            return "animation clip matches zero joints on the bound skeleton (check for a namespace prefix or hierarchy mismatch between the exported clip and the skeleton)"
        case .noTextComponent:
            return "Does not have a Text component"
        case .fontAssetNotFound:
            return "Font asset not found"
        case .fontMetricsDecodeFailed:
            return "Could not decode the font's .fontmetrics.json sidecar"
        case .noImageComponent:
            return "Does not have an Image component"
        case .imageAssetNotFound:
            return "Image asset not found"
        case .noButtonComponent:
            return "Does not have a Button component"
        case .noJoystickComponent:
            return "Does not have a Joystick component"
        }
    }
}

public func handleError(_ error: ErrorHandlingSystem) {
    Logger.logError(message: "\(error.rawValue): \(error.description)")
}

public func handleError(_ error: ErrorHandlingSystem, _ entityId: EntityID) {
    let name = getEntityName(entityId: entityId)
    handleError(error, name)
}

public func handleError(_ error: ErrorHandlingSystem, _ name: String) {
    Logger.logError(message: "\(error.rawValue): \(error.description) for \(name)")
}

public func handleError(_ error: ErrorHandlingSystem, _ argument: String, _ name: String) {
    Logger.logError(message: "\(error.rawValue): \(argument) \(error.description) for \(name)")
}

public func handleError(_ error: ErrorHandlingSystem, _ argument: String, _ entityId: EntityID) {
    let name = getEntityName(entityId: entityId)
    handleError(error, argument, name)
}

/// Describes a thrown error for a diagnostic message.
///
/// Errors thrown by Foundation or Metal are `NSError`s whose `localizedDescription`
/// carries the useful text (for example Metal's "This library is using a deployment
/// target ... that is not supported"), and a `LocalizedError` provides its own. A
/// plain Swift error has neither; its `localizedDescription` is only "The operation
/// couldn't be completed", so its Swift description is used instead.
func failureReason(for error: any Error) -> String {
    if let localized = error as? LocalizedError, let description = localized.errorDescription {
        return description
    }
    if type(of: error) is NSError.Type {
        return error.localizedDescription
    }
    return String(describing: error)
}

/// warnings
public func handleWarning(_ error: ErrorHandlingSystem, _ name: String) {
    Logger.logWarning(message: "\(error.rawValue): \(error.description) for \(name)")
}
