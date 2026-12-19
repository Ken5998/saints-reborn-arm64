// Checks Saints Reborn's x86-64 Linux guest memory safety net
// (project/src/guest_safety_net_x86_64.cpp, from patches/game/) on its own,
// with fake guest memory: the bad accesses the game makes turn into zeros and
// skipped instructions (general, byte, word, MOVBE, SSE and AVX loads, stores
// and read-modify-write with every addressing form, string instructions), a
// null call returns 0, calls and tail jumps through bad pointers return 0,
// ud2, int3 and a division by zero are skipped, a fault it cannot fix ends a
// worker thread, and on the main thread still ends the process instead of
// hanging it.
//
// Built for x86-64-v3 and run by scripts/test-safety-net.sh.

#include <fcntl.h>
#include <immintrin.h>
#include <pthread.h>
#include <signal.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>

#include <cstdint>
#include <cstdio>
#include <cstring>

#include "guest_safety_net.h"

// A function that tail-jumps through the pointer at [rdi] after setting RAX.
asm(R"(
    .text
    .globl sr_test_tail_jump
    .type sr_test_tail_jump, @function
sr_test_tail_jump:
    movq $9, %rax
    jmpq *(%rdi)
    .size sr_test_tail_jump, .-sr_test_tail_jump
)");
extern "C" uint64_t sr_test_tail_jump(uint64_t pointer_address);

namespace {

int g_failures = 0;

void Check(bool ok, const char* what) {
    std::printf("%s %s\n", ok ? "ok  " : "FAIL", what);
    if (!ok) ++g_failures;
}

uint8_t* g_base = nullptr;
uint64_t Guest(uint32_t address) { return reinterpret_cast<uint64_t>(g_base) + address; }

// A host address that is never mapped.
constexpr uint64_t kGarbage = 0x0000100000000000ull;

uint64_t LoadQ(uint64_t address) {
    uint64_t value = 0x1111;
    asm volatile("movq (%1), %0" : "+r"(value) : "r"(address) : "memory");
    return value;
}

bool AllZero(__m128i v) { return _mm_testz_si128(v, v); }

}  // namespace

int main() {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    // The guest's 4 GB, mapped like the SDK maps it on Linux (read-write
    // views), then low pages protected the way released memory is.
    g_base = static_cast<uint8_t*>(mmap(nullptr, 0x100000000ull, PROT_READ | PROT_WRITE,
                                        MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0));
    if (g_base == MAP_FAILED) {
        std::perror("mmap");
        return 2;
    }
    mprotect(g_base, 0x10000000, PROT_NONE);
    mprotect(g_base + 0x40000000, 0x10000, PROT_NONE);

    // A fault it cannot fix on the main thread (installed from there) still
    // ends the process, instead of hanging it in a fault loop.
    {
        const pid_t child = fork();
        if (child == 0) {
            dup2(open("/dev/null", O_WRONLY), 2);
            alarm(5);
            sr::InstallGuestSafetyNet(g_base);
            using Fn = void (*)();
            volatile uint64_t target = kGarbage;
            reinterpret_cast<Fn>(target)();
            _exit(0);
        }
        int status = 0;
        waitpid(child, &status, 0);
        Check(WIFSIGNALED(status) && WTERMSIG(status) == SIGSEGV,
              "unfixable fault on the main thread ends the process with SIGSEGV (no hang)");
    }

    sr::InstallGuestSafetyNet(g_base);

    Check(LoadQ(Guest(0x100)) == 0, "near-null guest read gives 0 (zero region)");
    {
        uint32_t value = 0x1111;
        asm volatile("movbel (%1), %0" : "+r"(value) : "r"(Guest(0x02000010)) : "memory");
        Check(value == 0, "low guest movbe load gives 0 and is skipped");
    }
    {
        uint64_t marker = 0;
        asm volatile("movq %1, (%2)\n\tmovq $7, %0" : "+r"(marker) : "r"(uint64_t(0x2222)),
                     "r"(Guest(0x03000000)) : "memory");
        Check(marker == 7, "low guest write is skipped");
    }
    {
        const uint64_t address = Guest(0x40000020);
        Check(LoadQ(address) == 0, "protected guest page is committed on demand");
        *reinterpret_cast<volatile uint32_t*>(address) = 0x12345678;
        Check(*reinterpret_cast<volatile uint32_t*>(address) == 0x12345678,
              "and is writable afterwards");
    }
    Check(LoadQ(kGarbage) == 0, "garbage host pointer read gives 0");
    {
        uint64_t rax = 0x5555123456789A34ull;
        asm volatile("movb (%%rdx), %%ah" : "+a"(rax) : "d"(kGarbage) : "memory");
        Check(rax == 0x5555123456780034ull, "mov ah, m8: only AH zeroed");
        rax = 0x5555123456789ABCull;
        asm volatile("movw (%%rdx), %%ax" : "+a"(rax) : "d"(kGarbage) : "memory");
        Check(rax == 0x5555123456780000ull, "mov ax, m16: only AX zeroed");
        uint64_t r9 = 0x77;
        asm volatile("movzbl 0x10(%1), %k0" : "+r"(r9) : "r"(kGarbage) : "memory");
        Check(r9 == 0, "movzx r32, m8: zero");
    }
    {
        __m128i v = _mm_set1_epi32(5);
        asm volatile("movdqu (%1), %0" : "+x"(v) : "r"(kGarbage) : "memory");
        Check(AllZero(v), "movdqu: xmm zeroed");
        v = _mm_set1_epi32(5);
        asm volatile("vmovdqu 0x40(%1), %0" : "+x"(v) : "r"(kGarbage) : "memory");
        Check(AllZero(v), "vmovdqu (VEX): xmm zeroed");
        __m128 f = _mm_set1_ps(5.0f);
        asm volatile("vbroadcastss (%1), %0" : "+x"(f) : "r"(kGarbage) : "memory");
        Check(AllZero(_mm_castps_si128(f)), "vbroadcastss (VEX map 0F38): zeroed");
        f = _mm_set1_ps(5.0f);
        asm volatile("movss (%1), %0" : "+x"(f) : "r"(kGarbage) : "memory");
        Check(AllZero(_mm_castps_si128(f)), "movss: zeroed");
    }
    {
        uint32_t marker = 0;
        asm volatile("addl $0x12345, 0x10(%1)\n\tmovl $7, %0" : "+r"(marker) : "r"(kGarbage) : "memory");
        Check(marker == 7, "add m32, imm32 is skipped (immediate counted)");
        marker = 0;
        asm volatile("cmpb $5, (%1)\n\tmovl $8, %0" : "+r"(marker) : "r"(kGarbage) : "memory", "cc");
        Check(marker == 8, "cmp m8, imm8 is skipped");
        marker = 0;
        asm volatile("movq %%rax, 0x1000(%1,%2,8)\n\tmovl $9, %0"
                     : "+r"(marker) : "r"(kGarbage), "r"(uint64_t(3)) : "memory", "rax");
        Check(marker == 9, "store with SIB and disp32 is skipped");
        marker = 0;
        asm volatile("movw $0x1234, 2(%1)\n\tmovl $10, %0" : "+r"(marker) : "r"(kGarbage) : "memory");
        Check(marker == 10, "mov m16, imm16 is skipped (66 prefix)");
        marker = 0;
        asm volatile("vmovups %%xmm3, (%1)\n\tmovl $11, %0" : "+r"(marker) : "r"(kGarbage) : "memory", "xmm3");
        Check(marker == 11, "vmovups store (VEX) is skipped");
        marker = 0;
        asm volatile("pshufd $0x1b, (%1), %%xmm4\n\tmovl $12, %0" : "+r"(marker) : "r"(kGarbage) : "memory", "xmm4");
        Check(marker == 12, "pshufd xmm, m128, imm8 is skipped");
    }
    {
        static uint8_t buffer[256];
        uint64_t count = 100, source = kGarbage, destination = reinterpret_cast<uint64_t>(buffer);
        asm volatile("rep movsb" : "+c"(count), "+S"(source), "+D"(destination) : : "memory");
        Check(count == 0, "rep movsb from a bad pointer ends (count 0)");
    }
    {
        using Fn = uint64_t (*)();
        volatile uint64_t null_target = 0;
        Fn fn = reinterpret_cast<Fn>(null_target);
        Check(fn() == 0, "call through a null pointer returns 0");
        Fn object = reinterpret_cast<Fn>(Guest(0x0F000040));
        Check(object() == 0, "call into the null object page returns 0");
        uint64_t last = 0;
#pragma clang loop unroll(disable)
        for (int i = 0; i < 25; ++i) last = fn();
        Check(last == 1, "the same null call repeated returns 1 after 20 times");
    }
    {
        uint64_t rax = 5;
        asm volatile("callq *(%%rdx)"
                     : "+a"(rax)
                     : "d"(kGarbage)
                     : "memory", "rcx", "rsi", "rdi", "r8", "r9", "r10", "r11", "cc");
        Check(rax == 0, "call through a bad pointer in memory is skipped with 0");
        uint64_t corrupt = 0x8000001E;
        rax = 5;
        asm volatile("callq *(%%rdx)"
                     : "+a"(rax)
                     : "d"(corrupt)
                     : "memory", "rcx", "rsi", "rdi", "r8", "r9", "r10", "r11", "cc");
        Check(rax == 0, "call through the known corrupted vtable is skipped with 0");
        Check(sr_test_tail_jump(kGarbage) == 0, "tail jump through a bad pointer returns 0 to the caller");
    }
    {
        asm volatile("ud2");
        asm volatile("int3");
        Check(true, "__builtin_trap (ud2) and __builtin_debugtrap (int3) are skipped");
        uint32_t quotient = 10, remainder = 0, divisor = 0;
        asm volatile("divl %2" : "+a"(quotient), "+d"(remainder) : "r"(divisor) : "cc");
        Check(quotient == 0 && remainder == 0, "integer division by zero gives 0");
        volatile uint32_t memory_divisor = 0;
        quotient = 10;
        remainder = 0;
        asm volatile("divl %2" : "+a"(quotient), "+d"(remainder) : "m"(memory_divisor) : "cc");
        Check(quotient == 0 && remainder == 0, "division by a zero in memory gives 0");
    }
    {
        pthread_t thread;
        pthread_create(
            &thread, nullptr,
            [](void*) -> void* {
                using Fn = void (*)();
                volatile uint64_t target = kGarbage;  // not near null: nothing to fix
                reinterpret_cast<Fn>(target)();
                return reinterpret_cast<void*>(1);
            },
            nullptr);
        void* result = reinterpret_cast<void*>(2);
        pthread_join(thread, &result);
        Check(result == nullptr, "worker thread with a fault it cannot fix ends (pthread_exit)");
    }
    std::printf("%s\n", g_failures ? "SOME CHECKS FAILED" : "all checks passed");
    return g_failures ? 1 : 0;
}
