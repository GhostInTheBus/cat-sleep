#import <Foundation/Foundation.h>

/// Runs the block and turns an Objective-C exception into an NSError.
/// AVAudioEngine raises exceptions that Swift cannot catch.
BOOL CatSleepTry(void (NS_NOESCAPE ^_Nonnull block)(void), NSError *_Nullable *_Nullable error);
