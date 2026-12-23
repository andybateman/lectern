// From albond/locked-gaze (https://github.com/albond/locked-gaze), Native/include/LGFramePipeline.h,
// commit 274f4e4744fc30005f471c44f626dbcc4ccdc5aa.
// MIT License, Copyright (c) 2026 albond. See Notices/LockedGaze-LICENSE.txt.
// Changes: adds LGGazeMeasurement and -measureGazeForPixelBuffer:error: (additive; nothing else edited).

#import <Foundation/Foundation.h>
#import <CoreVideo/CoreVideo.h>

NS_ASSUME_NONNULL_BEGIN

@interface LGTensorBuffer : NSObject
- (instancetype)initWithPointer:(void *)pointer count:(NSUInteger)count;
@property(nonatomic, readonly) void *pointer;
@property(nonatomic, readonly) NSUInteger count;
@end

/// Buffers are borrowed for one synchronous prediction. They must not escape it.
@protocol LGModelProvider <NSObject>
- (BOOL)predictModel:(NSString *)name
              inputs:(NSDictionary<NSString *, LGTensorBuffer *> *)inputs
             outputs:(NSDictionary<NSString *, LGTensorBuffer *> *)outputs
               error:(NSError * _Nullable * _Nullable)error;
@end

/// What one frame says about where the speaker looks, with nothing corrected. Angles are radians,
/// from the line to the camera: zero is looking into the lens. Added for Lectern.
@interface LGGazeMeasurement : NSObject
/// "measured" when the encoder ran, otherwise "bypass" with `reason`, the pipeline's own reasons.
@property(nonatomic, readonly) NSString *status;
@property(nonatomic, readonly) NSString *reason;
/// A face was found and tracked. False for no_face, invalid_face_box, face_outside_frame, landmark_confidence, invalid_face_geometry.
@property(nonatomic, readonly) BOOL faceFound;
/// `headPitch` and `headYaw` are set (the geometry worked), even when the eyes could not be read.
@property(nonatomic, readonly) BOOL hasHead;
@property(nonatomic, readonly) double headPitch;
@property(nonatomic, readonly) double headYaw;
/// The encoder's eye angles before any correction. Only meaningful when status is "measured".
@property(nonatomic, readonly) double eyePitch;
@property(nonatomic, readonly) double eyeYaw;
@property(nonatomic, readonly) BOOL blink;
@end

/// Confined to a single serial processing queue. No camera or network access.
@interface LGFramePipeline : NSObject
- (instancetype)initWithModels:(id<LGModelProvider>)models;
- (void)reset;
- (BOOL)processPixelBuffer:(CVPixelBufferRef)input
                     into:(CVPixelBufferRef)output
                    error:(NSError * _Nullable * _Nullable)error;
/// Runs the steps of processPixelBuffer:into:error: as far as the encoder and stops: no decoder, no
/// compositing, no output buffer, and `input` is only read. Keeps its own tracking state, so use a
/// pipeline of its own for it. Added for Lectern.
- (nullable LGGazeMeasurement *)measureGazeForPixelBuffer:(CVPixelBufferRef)input
                                                    error:(NSError * _Nullable * _Nullable)error;
@property(nonatomic, readonly) NSString *lastStatus;
@property(nonatomic, readonly) NSString *lastReason;
@property(nonatomic) BOOL profilingEnabled;
@property(nonatomic, readonly) NSDictionary<NSString *, NSNumber *> *lastStageTimings;
@end

NS_ASSUME_NONNULL_END
