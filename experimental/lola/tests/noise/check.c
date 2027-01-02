#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
int lite_filter(const int16_t *, int, int16_t *, float);

int main(void) {
    int16_t x[8501], out[8503] = {0};
    for (int i = 0; i < 8501; i++) x[i] = (i % 2 ? -1 : 1) * (i % 30000);
    assert(!lite_filter(x, 8191, out, 1));
    assert(!lite_filter(x, 464001, out, 1));
    assert(!lite_filter(x, 8501, x, 1));
    assert(!lite_filter(NULL, 8501, out, 1));
    out[0] = 29;
    out[8502] = 77;
    assert(lite_filter(x, 8501, out + 1, 0));
    for (int i = 0; i < 8501; i++) assert(abs(out[i+1] - x[i]) <= 1);
    assert(lite_filter(x, 8501, out + 1, 0.85f));
    assert(out[0] == 29 && out[8502] == 77);
    puts("Filter bounds and reconstruction passed");
}
