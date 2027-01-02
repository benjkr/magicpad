// A clock for the whole process that only moves when it is told to. Apple's frameworks follow it too: this replaces the functions
// they ask for the time, and those that start something later. Nothing waits: sim_next goes straight to what is due next.
//
// All times are in nanoseconds, like mach_absolute_time on a Mac with an Intel processor.

#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

// Private. The run loop uses them for its timers.
extern kern_return_t mk_timer_arm(mach_port_t, uint64_t);
extern kern_return_t mk_timer_arm_leeway(mach_port_t, uint64_t, uint64_t, uint64_t);
extern kern_return_t mk_timer_cancel(mach_port_t, uint64_t *);

static const uint64_t second = 1000000000;
static _Atomic uint64_t now;
static _Atomic int is_on;
/// The date when `now` was 0.
static uint64_t date_base;

// MARK: What time it is

static uint64_t my_absolute_time(void) { return is_on ? now : mach_absolute_time(); }
static uint64_t my_approximate_time(void) { return is_on ? now : mach_approximate_time(); }

static int is_uptime(clockid_t clock) {
    return clock == CLOCK_UPTIME_RAW || clock == CLOCK_UPTIME_RAW_APPROX || clock == CLOCK_MONOTONIC || clock == CLOCK_MONOTONIC_RAW;
}

/// The date only follows on the main thread, whose timers go by it. Other threads wait until a real date, and the graphics driver has
/// some of them.
static int follows(clockid_t clock) { return is_on && (is_uptime(clock) || (clock == CLOCK_REALTIME && pthread_main_np())); }

static uint64_t my_gettime_nsec(clockid_t clock) {
    if (!follows(clock)) return clock_gettime_nsec_np(clock);
    return is_uptime(clock) ? now : date_base + now;
}

static int my_gettime(clockid_t clock, struct timespec *time) {
    if (!follows(clock)) return clock_gettime(clock, time);
    uint64_t value = my_gettime_nsec(clock);
    *time = (struct timespec){ .tv_sec = value / second, .tv_nsec = value % second };
    return 0;
}

static int my_gettimeofday(struct timeval *time, void *zone) {
    if (!time || !follows(CLOCK_REALTIME)) return gettimeofday(time, zone);
    uint64_t date = date_base + now;
    *time = (struct timeval){ .tv_sec = date / second, .tv_usec = date % second / 1000 };
    return 0;
}

static double my_CFAbsoluteTime(void) {
    if (!is_on) return CFAbsoluteTimeGetCurrent();
    return (double)date_base / 1e9 - kCFAbsoluteTimeIntervalSince1970 + (double)now / 1e9;
}

// MARK: What is due later

typedef enum { TIMER, BLOCK, SOURCE } Kind;
typedef struct {
    Kind kind;
    uint64_t due;
    /// What was asked for first also comes first.
    uint64_t number;
    /// For a timer of the run loop.
    mach_port_t port;
    int is_quiet;
    dispatch_queue_t queue;
    dispatch_block_t block;
    dispatch_source_t source;
    uint64_t interval;
} Event;

static Event events[4096];
static int count;
static uint64_t total;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;

/// Only call these two with the lock.
static void add(Event event) {
    if (count == sizeof events / sizeof *events) abort();
    event.number = total++;
    events[count++] = event;
}
static void drop_timer(mach_port_t port) {
    for (int i = 0; i < count; i++) if (events[i].kind == TIMER && events[i].port == port) events[i--] = events[--count];
}

/// A time on this clock as one on the real clock.
static uint64_t real_time(uint64_t time) {
    uint64_t from = now;
    return mach_absolute_time() + (time > from ? time - from : 0);
}
/// Other values stand for a date, or for never.
static int is_time(dispatch_time_t time) { return (int64_t)time >= 0; }

static kern_return_t my_timer_arm(mach_port_t port, uint64_t due) {
    if (!is_on) return mk_timer_arm(port, due);
    pthread_mutex_lock(&lock);
    // Another thread that sets the main thread's timer earlier does so at a random moment, like Core Animation when it cleans up. That
    // waits for the next frame: a layout in between would start an animation a frame earlier in some runs.
    int is_quiet = !pthread_main_np();
    for (int i = 0; i < count; i++) {
        if (events[i].kind == TIMER && events[i].port == port && !events[i].is_quiet && due >= events[i].due) is_quiet = 0;
    }
    drop_timer(port);
    add((Event){ .kind = TIMER, .port = port, .due = due, .is_quiet = is_quiet });
    pthread_mutex_unlock(&lock);
    return KERN_SUCCESS;
}
static kern_return_t my_timer_arm_leeway(mach_port_t port, uint64_t flags, uint64_t due, uint64_t leeway) {
    return is_on ? my_timer_arm(port, due) : mk_timer_arm_leeway(port, flags, due, leeway);
}
static kern_return_t my_timer_cancel(mach_port_t port, uint64_t *result) {
    if (is_on) {
        pthread_mutex_lock(&lock);
        drop_timer(port);
        pthread_mutex_unlock(&lock);
    }
    return mk_timer_cancel(port, result);
}

static int is_from(void *caller, const char *name) {
    Dl_info info;
    return dladdr(caller, &info) && info.dli_fname && strstr(info.dli_fname, name);
}

static void after(dispatch_time_t due, dispatch_queue_t queue, dispatch_block_t block) {
    dispatch_retain(queue);
    pthread_mutex_lock(&lock);
    add((Event){ .kind = BLOCK, .due = due, .queue = queue, .block = _Block_copy(block) });
    pthread_mutex_unlock(&lock);
}
static void my_after(dispatch_time_t due, dispatch_queue_t queue, dispatch_block_t block) {
    if (!is_on || !is_time(due)) return dispatch_after(due, queue, block);
    // The graphics driver does its housekeeping in real time. In here, it would only make the views update at random moments.
    void *caller = __builtin_return_address(0);
    if (is_from(caller, "/Extensions/") || is_from(caller, "reims")) return dispatch_after(real_time(due), queue, block);
    after(due, queue, block);
}
/// Apple's frameworks use this one. On other queues than the main one it is for housekeeping, in real time.
static void my_after_f(dispatch_time_t due, dispatch_queue_t queue, void *context, dispatch_function_t work) {
    if (!is_on || !is_time(due)) return dispatch_after_f(due, queue, context, work);
    if (queue != dispatch_get_main_queue()) return dispatch_after_f(real_time(due), queue, context, work);
    after(due, queue, ^{ work(context); });
}

/// The kernel keeps these timers in real time. A time on this clock is long past for it, so they would fire again and again. Apple's
/// frameworks use them for housekeeping, and get a real time. Those made in Swift are the app's own, and sim_next starts them.
static void my_source_set_timer(dispatch_source_t source, dispatch_time_t start, uint64_t interval, uint64_t leeway) {
    if (!is_on || !is_time(start)) return dispatch_source_set_timer(source, start, interval, leeway);
    if (!is_from(__builtin_return_address(0), "libswiftDispatch")) {
        return dispatch_source_set_timer(source, real_time(start), interval, leeway);
    }
    dispatch_source_set_timer(source, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    pthread_mutex_lock(&lock);
    for (int i = 0; i < count; i++) if (events[i].kind == SOURCE && events[i].source == source) events[i--] = events[--count];
    add((Event){ .kind = SOURCE, .due = start > now ? start : now, .source = source, .interval = interval });
    pthread_mutex_unlock(&lock);
}

// MARK: For the simulation

void sim_start(void) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    if (base.numer != base.denom) {
        fputs("The simulation only works on a Mac with an Intel processor.\n", stderr);
        exit(1);
    }
    now = mach_absolute_time();
    date_base = clock_gettime_nsec_np(CLOCK_REALTIME) - now;
    is_on = 1;
}
uint64_t sim_now(void) { return now; }
uint64_t sim_real(void) { return mach_absolute_time(); }

/// Makes a timer of the run loop go off, and waits for the kernel to say so.
static void fire(mach_port_t port) {
    mk_timer_arm(port, 1);
    for (int i = 0; i < 200; i++) {
        mach_port_status_t status;
        mach_msg_type_number_t size = MACH_PORT_RECEIVE_STATUS_COUNT;
        kern_return_t result = mach_port_get_attributes(
            mach_task_self(), port, MACH_PORT_RECEIVE_STATUS, (mach_port_info_t)&status, &size);
        if (result != KERN_SUCCESS || status.mps_msgcount) return;
        usleep(20);
    }
}

/// Moves the clock there before anything starts. What is due until then then comes late, like on a slow Mac, but only once: a timer that
/// starts itself again is next due after that.
void sim_jump(uint64_t to) { if (to > now) now = to; }

/// Moves the clock to the next thing due until then, and starts that. If there is none, moves it there and returns 0.
int sim_next(uint64_t until) {
    while (1) {
        pthread_mutex_lock(&lock);
        int next = -1;
        for (int i = 0; i < count; i++) {
            if (events[i].due > until + 1000) continue;
            if (next < 0 || events[i].due < events[next].due
                || (events[i].due == events[next].due && events[i].number < events[next].number)) next = i;
        }
        if (next < 0) {
            if (until > now) now = until;
            pthread_mutex_unlock(&lock);
            return 0;
        }
        Event event = events[next];
        events[next] = events[--count];
        if (event.is_quiet) {
            pthread_mutex_unlock(&lock);
            fire(event.port);
            continue;
        }
        if (event.due > now) now = event.due;
        // A little time always passes. Otherwise something that asks whether it is time yet, and waits for the rest, would ask forever.
        now += 1000;
        int is_cancelled = event.kind == SOURCE && dispatch_source_testcancel(event.source);
        if (event.kind == SOURCE && !is_cancelled && (int64_t)event.interval > 0) {
            Event again = event;
            again.due += event.interval;
            add(again);
        }
        pthread_mutex_unlock(&lock);

        switch (event.kind) {
        case TIMER:
            fire(event.port);
            break;
        case SOURCE:
            if (is_cancelled) break;
            dispatch_source_set_timer(event.source, DISPATCH_TIME_NOW, DISPATCH_TIME_FOREVER, 0);
            usleep(300);
            break;
        case BLOCK:
            if (event.queue == dispatch_get_main_queue()) {
                dispatch_async(event.queue, event.block);
            } else {
                // Waits for it, so that what it does belongs to this frame. But not long, because it may wait for the main thread.
                dispatch_semaphore_t done = dispatch_semaphore_create(0);
                dispatch_async(event.queue, ^{
                    event.block();
                    dispatch_semaphore_signal(done);
                });
                dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 50000000));
            }
            _Block_release(event.block);
            dispatch_release(event.queue);
            break;
        }
        return 1;
    }
}

#define REPLACE(mine, original) \
    __attribute__((used, section("__DATA,__interpose"))) static struct { const void *a, *b; } \
        replace_##original = { (const void *)mine, (const void *)original };
REPLACE(my_absolute_time, mach_absolute_time)
REPLACE(my_approximate_time, mach_approximate_time)
REPLACE(my_CFAbsoluteTime, CFAbsoluteTimeGetCurrent)
REPLACE(my_gettime_nsec, clock_gettime_nsec_np)
REPLACE(my_gettime, clock_gettime)
REPLACE(my_gettimeofday, gettimeofday)
REPLACE(my_timer_arm, mk_timer_arm)
REPLACE(my_timer_arm_leeway, mk_timer_arm_leeway)
REPLACE(my_timer_cancel, mk_timer_cancel)
REPLACE(my_after, dispatch_after)
REPLACE(my_after_f, dispatch_after_f)
REPLACE(my_source_set_timer, dispatch_source_set_timer)
