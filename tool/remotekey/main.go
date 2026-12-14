// remotekey: a virtual keyboard on an Android TV over /dev/uhid, to test the
// app like with the remote, including held keys (Android repeats them as it
// does for the physical remote). The adb shell user may use /dev/uhid.
//
//	remotekey tap:RIGHT tap:RIGHT:5 hold:RIGHT:2.5 sleep:1 tap:OK tap:BACK
//
// Keys: UP DOWN LEFT RIGHT OK(Enter) BACK(Escape). tap:K:N = N presses.
package main

import (
	"encoding/binary"
	"fmt"
	"os"
	"strconv"
	"strings"
	"time"
)

const (
	uhidDestroy = 1
	uhidCreate2 = 11
	uhidInput2  = 12
	eventSize   = 4380 // sizeof(struct uhid_event)
)

// Standard boot keyboard report descriptor.
var reportDesc = []byte{
	0x05, 0x01, 0x09, 0x06, 0xa1, 0x01, 0x05, 0x07, 0x19, 0xe0, 0x29, 0xe7, 0x15, 0x00, 0x25, 0x01,
	0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0x95, 0x01, 0x75, 0x08, 0x81, 0x01, 0x95, 0x06, 0x75, 0x08,
	0x15, 0x00, 0x25, 0x65, 0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81, 0x00, 0xc0,
}

var usage = map[string]byte{"RIGHT": 0x4f, "LEFT": 0x50, "DOWN": 0x51, "UP": 0x52, "OK": 0x28, "BACK": 0x29}

func write(f *os.File, typ uint32, payload []byte) {
	buf := make([]byte, eventSize)
	binary.LittleEndian.PutUint32(buf, typ)
	copy(buf[4:], payload)
	if _, err := f.Write(buf); err != nil {
		fmt.Fprintln(os.Stderr, "write:", err)
		os.Exit(1)
	}
}

func report(f *os.File, key byte) {
	p := make([]byte, 2+8)
	binary.LittleEndian.PutUint16(p, 8)
	p[2+2] = key // modifiers, reserved, then the first key slot
	write(f, uhidInput2, p)
}

func main() {
	f, err := os.OpenFile("/dev/uhid", os.O_RDWR, 0)
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer f.Close()

	c := make([]byte, 128+64+64+2+2+4+4+4+4+len(reportDesc))
	copy(c, "tripletv-remotekey")
	o := 128 + 64 + 64
	binary.LittleEndian.PutUint16(c[o:], uint16(len(reportDesc)))
	binary.LittleEndian.PutUint16(c[o+2:], 0x03)   // BUS_USB
	binary.LittleEndian.PutUint32(c[o+4:], 0x1234) // vendor
	binary.LittleEndian.PutUint32(c[o+8:], 0x5678) // product
	copy(c[o+20:], reportDesc)
	write(f, uhidCreate2, c)
	defer write(f, uhidDestroy, nil)
	time.Sleep(700 * time.Millisecond) // let Android register the keyboard

	for _, step := range os.Args[1:] {
		parts := strings.Split(step, ":")
		switch parts[0] {
		case "sleep":
			s, _ := strconv.ParseFloat(parts[1], 64)
			time.Sleep(time.Duration(s * float64(time.Second)))
		case "tap", "hold":
			k, ok := usage[strings.ToUpper(parts[1])]
			if !ok {
				fmt.Fprintln(os.Stderr, "unknown key", parts[1])
				os.Exit(2)
			}
			n, hold := 1, 0.08
			if parts[0] == "hold" && len(parts) > 2 {
				hold, _ = strconv.ParseFloat(parts[2], 64)
			}
			if parts[0] == "tap" && len(parts) > 2 {
				n, _ = strconv.Atoi(parts[2])
			}
			for i := 0; i < n; i++ {
				report(f, k)
				time.Sleep(time.Duration(hold * float64(time.Second)))
				report(f, 0)
				if i < n-1 {
					time.Sleep(220 * time.Millisecond)
				}
			}
		}
	}
	time.Sleep(200 * time.Millisecond)
}
