// FilePath: apps/mobile/ios-ui-tests/test-support.m
// Loaded by simulator.sh into every app of the test simulator.
// A crash is written to SV_CRASH_NOTES and the app exits, because macOS shows a crash window for a
// simulator app as for any other. With SV_STAND_IN_MICROPHONE set, the app under test hears a made-up
// tone: Apple's audio code aborts an app whose simulator has a busy audio service.
#import <AVFAudio/AVFAudio.h>
#import <execinfo.h>
#import <fcntl.h>
#import <mach/mach_time.h>
#import <objc/runtime.h>
#import <signal.h>
#import <unistd.h>

static char notes_path[1024];
static char crash_stack[64 * 1024];

static void leave_a_note(int signal_number) {
    int file = open(notes_path, O_WRONLY | O_CREAT | O_APPEND, 0600);
    if (file >= 0) {
        void *frames[64];
        dprintf(file, "%s stopped by signal %d\n", getprogname(), signal_number);
        backtrace_symbols_fd(frames, backtrace(frames, 64), file);
    }
    _exit(128 + signal_number);
}

static void catch_crashes(const char *folder) {
    snprintf(notes_path, sizeof notes_path, "%s/%s-%d.txt", folder, getprogname(), getpid());
    // The first backtrace loads a library, which a crashing process may not manage.
    void *frame[1];
    backtrace(frame, 1);
    stack_t stack = {.ss_sp = crash_stack, .ss_size = sizeof crash_stack};
    sigaltstack(&stack, NULL);
    struct sigaction action = {.sa_handler = leave_a_note, .sa_flags = SA_ONSTACK};
    sigfillset(&action.sa_mask);
    const int signals[] = {SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE, SIGSYS};
    for (size_t index = 0; index < sizeof signals / sizeof *signals; index++) {
        sigaction(signals[index], &action, NULL);
    }
}

/// Answers for the input node of every engine, and says whether the microphone is on.
@interface StandInMicrophone : NSObject
@property(nonatomic, copy) AVAudioNodeTapBlock tap;
@property(nonatomic) dispatch_source_t timer;
@property(nonatomic) AVAudioPlayer *silence;
@end

/// One second of silence as a 16 kHz mono PCM16 WAV.
static NSData *silent_wav(void) {
    const uint32_t rate = 16000, bytes = rate * 2;
    struct __attribute__((packed)) {
        char riff[4]; uint32_t size; char wave[4], fmt[4]; uint32_t fmt_size;
        uint16_t pcm, channels; uint32_t rate, bytes_per_second; uint16_t block, bits;
        char data[4]; uint32_t data_size;
    } header = {{'R', 'I', 'F', 'F'}, 36 + bytes, {'W', 'A', 'V', 'E'}, {'f', 'm', 't', ' '}, 16,
                1, 1, rate, rate * 2, 2, 16, {'d', 'a', 't', 'a'}, bytes};
    NSMutableData *wav = [NSMutableData dataWithBytes:&header length:sizeof header];
    [wav increaseLengthBy:bytes];
    return wav;
}

@implementation StandInMicrophone

+ (instancetype)shared {
    static StandInMicrophone *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [self new]; });
    return shared;
}

- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus {
    return [[objc_getClass("AVAudioFormat") alloc] initStandardFormatWithSampleRate:48000 channels:1];
}

- (AVAudioFormat *)inputFormatForBus:(AVAudioNodeBus)bus {
    return [self outputFormatForBus:bus];
}

- (void)installTapOnBus:(AVAudioNodeBus)bus
             bufferSize:(AVAudioFrameCount)size
                 format:(AVAudioFormat *)format
                  block:(AVAudioNodeTapBlock)block {
    self.tap = block;
}

- (void)removeTapOnBus:(AVAudioNodeBus)bus {
    self.tap = nil;
}

- (void)turnOn {
    if (self.timer) return;
    AVAudioFormat *format = [self outputFormatForBus:0];
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0);
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 10, NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        AVAudioNodeTapBlock tap = self.tap;
        if (!tap) return;
        AVAudioPCMBuffer *sound = [[objc_getClass("AVAudioPCMBuffer") alloc] initWithPCMFormat:format
                                                                                 frameCapacity:4800];
        sound.frameLength = 4800;
        for (int index = 0; index < 4800; index++) {
            sound.floatChannelData[0][index] = 0.3f * sinf(index * 2 * (float)M_PI * 180 / 48000);
        }
        tap(sound, [objc_getClass("AVAudioTime") timeWithHostTime:mach_absolute_time()]);
    });
    self.timer = timer;
    dispatch_resume(timer);
    // iOS suspends a background app that neither records nor plays, as the real microphone would.
    if (!self.silence) {
        self.silence = [[objc_getClass("AVAudioPlayer") alloc] initWithData:silent_wav() error:NULL];
        self.silence.numberOfLoops = -1;
    }
    if (![self.silence play]) NSLog(@"test-support: the silence did not play");
}

- (void)turnOff {
    if (!self.timer) return;
    dispatch_source_cancel(self.timer);
    self.timer = nil;
    [self.silence stop];
}

@end

static void replace(Class class, SEL name, id block) {
    Method method = class_getInstanceMethod(class, name);
    if (!method) {
        fprintf(stderr, "test-support: no %s\n", sel_getName(name));
        abort();
    }
    method_setImplementation(method, imp_implementationWithBlock(block));
}

static void stand_in_for_the_microphone(void) {
    StandInMicrophone *microphone = [StandInMicrophone shared];
    Class engine = objc_getClass("AVAudioEngine");
    replace(engine, @selector(inputNode), ^(id self) { return microphone; });
    replace(engine, @selector(prepare), ^(id self) {});
    replace(engine, @selector(startAndReturnError:), ^BOOL(id self, NSError **error) {
        [microphone turnOn];
        return YES;
    });
    replace(engine, @selector(stop), ^(id self) { [microphone turnOff]; });
    replace(engine, @selector(isRunning), ^BOOL(id self) { return microphone.timer != nil; });
    Class session = objc_getClass("AVAudioSession");
    replace(session, @selector(setActive:error:), ^BOOL(id self, BOOL active, NSError **error) {
        return YES;
    });
    replace(session, @selector(setActive:withOptions:error:),
            ^BOOL(id self, BOOL active, NSUInteger options, NSError **error) { return YES; });
}

__attribute__((constructor)) static void support_the_tests(void) {
    const char *folder = getenv("SV_CRASH_NOTES");
    // iOS's own processes load this library too, and are left alone.
    NSString *program = NSProcessInfo.processInfo.arguments.firstObject;
    if (!folder || ![program containsString:@"/Containers/Bundle/Application/"]) return;
    catch_crashes(folder);
    if (getenv("SV_STAND_IN_MICROPHONE") && [program hasSuffix:@"/Simple Voice.app/Simple Voice"]) {
        stand_in_for_the_microphone();
    }
}
