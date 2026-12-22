#import <Foundation/Foundation.h>
#import "MSModels.h"

enum {
    MS_PLAY_SEQUENTIAL = 0,
    MS_PLAY_REPEAT_ONE = 1,
    MS_PLAY_SHUFFLE = 2,
    MS_PLAY_PSEUDO_RANDOM = 3
};
enum {
    MS_SORT_CUSTOM = 0,
    MS_SORT_LEXICO = 1,
    MS_SORT_RANDOM = 2
};

uint32_t MSNextRandom(uint32_t *state);
void MSAddRecentHistory(NSMutableArray *history, NSInteger index);
uint32_t MSRuntimeSeed(NSInteger currentIndex, BOOL plusOne);
NSInteger MSPickNextIndex(NSInteger playMode, NSInteger currentIndex, NSInteger count,
                          NSArray *recentHistory, uint32_t seed, BOOL manual);
NSInteger MSManualNextIndex(NSInteger currentIndex, NSInteger count);
NSInteger MSManualPrevIndex(NSInteger currentIndex, NSInteger count);
void MSApplySort(NSMutableArray *playlist, NSInteger sortMode, uint32_t seed);
NSString *MSPlayModeName(NSInteger mode);
NSString *MSSortModeName(NSInteger mode);
