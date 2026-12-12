# Host unit tests for muxlink_codec (no ESP-IDF needed): make -C esp32/components/muxlink_codec/test
CC ?= cc
CFLAGS ?= -O2 -g -Wall -Wextra -Werror -fsanitize=address,undefined -I../include

test: test_codec
	./test_codec

test_codec: test_codec.c ../muxlink_codec.c ../include/muxlink_codec.h
	$(CC) $(CFLAGS) -o $@ test_codec.c ../muxlink_codec.c

clean:
	rm -f test_codec
.PHONY: test clean
