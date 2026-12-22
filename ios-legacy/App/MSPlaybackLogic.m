#import "MSPlaybackLogic.h"
#import <QuartzCore/QuartzCore.h>

uint32_t MSNextRandom(uint32_t *state) {
    *state = (*state) * 1664525u + 1013904223u;
    return (*state) >> 8;
}

void MSAddRecentHistory(NSMutableArray *history, NSInteger index) {
    if (index < 0) return;
    NSNumber *num = @(index);
    NSUInteger found = [history indexOfObject:num];
    if (found != NSNotFound) [history removeObjectAtIndex:found];
    [history insertObject:num atIndex:0];
    while ([history count] > 30) [history removeLastObject];
}

uint32_t MSRuntimeSeed(NSInteger currentIndex, BOOL plusOne) {
    double now = [[NSDate date] timeIntervalSince1970];
    uint32_t ticks = (uint32_t)(int64_t)(now * 1000.0);
    NSInteger idx = plusOne ? (currentIndex + 1) : currentIndex;
    uint32_t idxPart = (uint32_t)idx * 2654435761u;
    return ticks ^ idxPart;
}

NSInteger MSPickNextIndex(NSInteger playMode, NSInteger currentIndex, NSInteger count,
                          NSArray *recentHistory, uint32_t seed, BOOL manual) {
    if (count <= 0) return -1;
    if (playMode == MS_PLAY_REPEAT_ONE && !manual) return currentIndex;
    if (playMode == MS_PLAY_SEQUENTIAL || playMode == MS_PLAY_REPEAT_ONE) {
        NSInteger next = currentIndex + 1;
        return next >= count ? 0 : next;
    }
    if (playMode == MS_PLAY_SHUFFLE) {
        if (count == 1) return 0;
        uint32_t state = seed ^ ((uint32_t)currentIndex * 2654435761u);
        for (int i = 0; i < 32; i++) {
            NSInteger cand = (NSInteger)(MSNextRandom(&state) % (uint32_t)count);
            if (cand != currentIndex) return cand;
        }
        return (currentIndex + 1) % count;
    }
    // 伪随机（iPod 智能洗牌）
    if (count == 1) return 0;
    uint32_t state = seed ^ ((uint32_t)(currentIndex + 1) * 2654435761u);
    int64_t bestScore = -1;
    NSInteger best = (currentIndex + 1) % count;
    NSInteger probes = MIN(count * 3, 200);
    for (NSInteger i = 0; i < probes; i++) {
        NSInteger cand = (NSInteger)(MSNextRandom(&state) % (uint32_t)count);
        if (cand == currentIndex) continue;
        int64_t score = 0;
        BOOL seen = NO;
        NSInteger hcount = (NSInteger)[recentHistory count];
        for (NSInteger k = 0; k < hcount; k++) {
            if ([recentHistory[k] integerValue] == cand) {
                seen = YES;
                int64_t recency = (int64_t)(hcount - k);
                score -= recency * 1000;
                break;
            }
        }
        if (!seen) score += 100000;
        score += (int64_t)(MSNextRandom(&state) % 1000u);
        if (score > bestScore) {
            bestScore = score;
            best = cand;
        }
    }
    return best;
}

NSInteger MSManualNextIndex(NSInteger currentIndex, NSInteger count) {
    if (count <= 0) return -1;
    NSInteger next = currentIndex + 1;
    return next >= count ? 0 : next;
}

NSInteger MSManualPrevIndex(NSInteger currentIndex, NSInteger count) {
    if (count <= 0) return -1;
    NSInteger prev = currentIndex - 1;
    return prev < 0 ? count - 1 : prev;
}

void MSApplySort(NSMutableArray *playlist, NSInteger sortMode, uint32_t seed) {
    NSUInteger n = [playlist count];
    if (sortMode == MS_SORT_RANDOM) {
        if (n <= 1) return;
        uint32_t state = seed;
        NSMutableArray *order = [NSMutableArray arrayWithCapacity:n];
        for (NSUInteger i = 0; i < n; i++) [order addObject:@(i)];
        NSUInteger i = n;
        while (i > 1) {
            NSUInteger j = (NSUInteger)(MSNextRandom(&state) % (uint32_t)i);
            [order exchangeObjectAtIndex:i - 1 withObjectAtIndex:j];
            i--;
        }
        NSArray *copy = [playlist copy];
        [playlist removeAllObjects];
        for (NSNumber *idx in order) [playlist addObject:copy[[idx unsignedIntegerValue]]];
    } else if (sortMode == MS_SORT_LEXICO) {
        [playlist sortUsingComparator:^NSComparisonResult(MSTrack *a, MSTrack *b) {
            NSString *ta = [[a displayTitle] lowercaseString];
            NSString *tb = [[b displayTitle] lowercaseString];
            NSComparisonResult r = [ta compare:tb];
            if (r != NSOrderedSame) return r;
            return [[[a displayArtist] lowercaseString] compare:[[b displayArtist] lowercaseString]];
        }];
    }
}

NSString *MSPlayModeName(NSInteger mode) {
    switch (mode) {
        case MS_PLAY_REPEAT_ONE: return @"单曲";
        case MS_PLAY_SHUFFLE: return @"随机";
        case MS_PLAY_PSEUDO_RANDOM: return @"智能";
        default: return @"顺序";
    }
}

NSString *MSSortModeName(NSInteger mode) {
    switch (mode) {
        case MS_SORT_LEXICO: return @"字典";
        case MS_SORT_RANDOM: return @"随机";
        default: return @"自定义";
    }
}
