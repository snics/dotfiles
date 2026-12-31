//! Probe the default output device and, if it delivers no IO, revive it by
//! cycling its sample rate. Used by audio-restart.zsh, which compiles this file
//! with plain `rustc`: std only, no crates.
//!
//! Usage: audio-restart [--check]     --check only probes, never changes anything
//! Exit:  0 = output works, 1 = output is dead, 2 = no default output / bad usage

use std::ffi::{CStr, c_char, c_void};
use std::process::ExitCode;
use std::ptr::{null, null_mut};
use std::sync::atomic::{AtomicU32, Ordering};
use std::thread::sleep;
use std::time::Duration;

type AudioObjectId = u32;
type OsStatus = i32;
type IoProc = extern "C" fn(
    AudioObjectId,
    *const c_void,
    *const AudioBufferList,
    *const c_void,
    *mut AudioBufferList,
    *const c_void,
    *mut c_void,
) -> OsStatus;

#[repr(C)]
struct PropertyAddress {
    selector: u32,
    scope: u32,
    element: u32,
}

#[repr(C)]
struct AudioBuffer {
    channels: u32,
    byte_size: u32,
    data: *mut c_void,
}

/// Variable-length C struct: `buffers` really holds `count` entries.
#[repr(C)]
struct AudioBufferList {
    count: u32,
    buffers: [AudioBuffer; 1],
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
struct ValueRange {
    min: f64,
    max: f64,
}

#[link(name = "CoreAudio", kind = "framework")]
unsafe extern "C" {
    fn AudioObjectGetPropertyData(
        id: AudioObjectId,
        address: *const PropertyAddress,
        qualifier_size: u32,
        qualifier: *const c_void,
        size: *mut u32,
        data: *mut c_void,
    ) -> OsStatus;
    fn AudioObjectSetPropertyData(
        id: AudioObjectId,
        address: *const PropertyAddress,
        qualifier_size: u32,
        qualifier: *const c_void,
        size: u32,
        data: *const c_void,
    ) -> OsStatus;
    fn AudioDeviceCreateIOProcID(
        id: AudioObjectId,
        callback: IoProc,
        client_data: *mut c_void,
        proc_id: *mut *mut c_void,
    ) -> OsStatus;
    fn AudioDeviceDestroyIOProcID(id: AudioObjectId, proc_id: *mut c_void) -> OsStatus;
    fn AudioDeviceStart(id: AudioObjectId, proc_id: *mut c_void) -> OsStatus;
    fn AudioDeviceStop(id: AudioObjectId, proc_id: *mut c_void) -> OsStatus;
}

#[link(name = "CoreFoundation", kind = "framework")]
unsafe extern "C" {
    fn CFStringGetCString(s: *const c_void, buf: *mut c_char, size: isize, encoding: u32) -> u8;
    fn CFRelease(object: *const c_void);
}

const SYSTEM_OBJECT: AudioObjectId = 1;
const UNKNOWN_OBJECT: AudioObjectId = 0;
const UTF8: u32 = 0x0800_0100;

const DEFAULT_OUTPUT: &[u8; 4] = b"dOut";
const NAME: &[u8; 4] = b"lnam";
const NOMINAL_RATE: &[u8; 4] = b"nsrt";
const AVAILABLE_RATES: &[u8; 4] = b"nsr#";

static CALLBACKS: AtomicU32 = AtomicU32::new(0);

fn address(selector: &[u8; 4]) -> PropertyAddress {
    PropertyAddress {
        selector: u32::from_be_bytes(*selector),
        scope: u32::from_be_bytes(*b"glob"),
        element: 0,
    }
}

/// Read a property into `out`; returns how many elements were written.
/// `T` must match the C type of the property and be valid for any bit pattern.
fn read<T: Copy>(id: AudioObjectId, selector: &[u8; 4], out: &mut [T]) -> Option<usize> {
    let mut size = size_of_val(out) as u32;
    let data = out.as_mut_ptr().cast();
    let status =
        unsafe { AudioObjectGetPropertyData(id, &address(selector), 0, null(), &mut size, data) };
    (status == 0).then(|| size as usize / size_of::<T>())
}

fn default_output() -> Option<AudioObjectId> {
    let mut id = [UNKNOWN_OBJECT];
    read(SYSTEM_OBJECT, DEFAULT_OUTPUT, &mut id)?;
    (id[0] != UNKNOWN_OBJECT).then_some(id[0])
}

fn name(device: AudioObjectId) -> Option<String> {
    let mut string = [null::<c_void>()];
    read(device, NAME, &mut string)?;
    if string[0].is_null() {
        return None;
    }
    let mut buf = [0 as c_char; 256];
    unsafe {
        let ok = CFStringGetCString(string[0], buf.as_mut_ptr(), buf.len() as isize, UTF8);
        CFRelease(string[0]);
        (ok != 0).then(|| CStr::from_ptr(buf.as_ptr()).to_string_lossy().into_owned())
    }
}

extern "C" fn play_silence(
    _device: AudioObjectId,
    _now: *const c_void,
    _input: *const AudioBufferList,
    _input_time: *const c_void,
    output: *mut AudioBufferList,
    _output_time: *const c_void,
    _client_data: *mut c_void,
) -> OsStatus {
    // SAFETY: CoreAudio passes a valid list with `count` buffers of `byte_size` bytes.
    unsafe {
        let buffers = (&raw const (*output).buffers).cast::<AudioBuffer>();
        for i in 0..(*output).count as usize {
            let buffer = &*buffers.add(i);
            if !buffer.data.is_null() {
                buffer
                    .data
                    .cast::<u8>()
                    .write_bytes(0, buffer.byte_size as usize);
            }
        }
    }
    CALLBACKS.fetch_add(1, Ordering::Relaxed);
    0
}

/// Play silence and see whether the device asks for data. A dead endpoint
/// makes `AudioDeviceStart` block for about 10 s.
fn works(device: AudioObjectId) -> bool {
    let fired = || CALLBACKS.load(Ordering::Relaxed) > 0;
    let mut proc_id = null_mut();
    CALLBACKS.store(0, Ordering::Relaxed);
    unsafe {
        if AudioDeviceCreateIOProcID(device, play_silence, null_mut(), &mut proc_id) != 0 {
            return false;
        }
        if AudioDeviceStart(device, proc_id) == 0 {
            wait_until(30, fired);
        }
        AudioDeviceStop(device, proc_id);
        AudioDeviceDestroyIOProcID(device, proc_id);
    }
    fired()
}

/// Poll `done` every 100 ms, at most `tries` times.
fn wait_until(tries: u32, done: impl Fn() -> bool) -> bool {
    for _ in 0..tries {
        if done() {
            return true;
        }
        sleep(Duration::from_millis(100));
    }
    done()
}

fn rate(device: AudioObjectId) -> Option<f64> {
    let mut rate = [0.0];
    read(device, NOMINAL_RATE, &mut rate)?;
    Some(rate[0])
}

fn set_rate(device: AudioObjectId, wanted: f64) -> bool {
    let size = size_of::<f64>() as u32;
    let data = (&raw const wanted).cast();
    let status = unsafe {
        AudioObjectSetPropertyData(device, &address(NOMINAL_RATE), 0, null(), size, data)
    };
    let ok = status == 0 && wait_until(20, || rate(device) == Some(wanted));
    sleep(Duration::from_secs(1)); // let the driver settle
    ok
}

/// Switch to another supported rate and back to the original one.
fn cycle_rate(device: AudioObjectId) -> Result<(), String> {
    let original = rate(device).ok_or("cannot read the sample rate")?;
    let mut ranges = [ValueRange::default(); 32];
    let count = read(device, AVAILABLE_RATES, &mut ranges).ok_or("cannot list sample rates")?;
    let other = ranges[..count]
        .iter()
        .rev()
        .flat_map(|range| [range.min, range.max])
        .find(|&candidate| candidate != original)
        .ok_or("only one sample rate available")?;

    println!("  cycling sample rate: {original} -> {other} -> {original} Hz");
    set_rate(device, other);
    if set_rate(device, original) {
        Ok(())
    } else {
        Err(format!("could not restore {original} Hz"))
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let check_only = match args.as_slice() {
        [] => false,
        [flag] if flag == "--check" => true,
        _ => return ExitCode::from(2),
    };
    let Some(device) = default_output() else {
        eprintln!("no default output device");
        return ExitCode::from(2);
    };
    let name = name(device).unwrap_or_else(|| "unknown device".into());

    if works(device) {
        println!("{name}: works");
        return ExitCode::SUCCESS;
    }
    println!("{name}: dead (no IO)");
    if check_only {
        return ExitCode::FAILURE;
    }
    if let Err(error) = cycle_rate(device) {
        eprintln!("  {error}");
        return ExitCode::FAILURE;
    }
    if works(device) {
        println!("{name}: works again");
        ExitCode::SUCCESS
    } else {
        println!("{name}: still dead");
        ExitCode::FAILURE
    }
}
