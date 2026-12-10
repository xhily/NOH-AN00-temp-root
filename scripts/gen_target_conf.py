#!/usr/bin/env python3
"""Generate /data/local/tmp/target.conf (54 TGT_* offsets) for NOH-AN00 4.2.0.196.
Reuses generate_target.py's ImageReader (capstone) for field-offset and
trace-event-id resolution.  text_base = _text."""
import sys, re
sys.path.insert(0, '.')
from generate_target import (parse_kallsyms, parse_config, ImageReader,
                             lookup, lookup_func, lookup_jt, h)

SYMS = parse_kallsyms('kallsyms.txt')
CFG = parse_config('config.txt')
TEXT = lookup(SYMS, '_text')
IMG = ImageReader('Image.raw', TEXT, SYMS)

def off(name):
    return lookup(SYMS, name) - TEXT

def foff(func):
    return lookup_func(SYMS, func) - TEXT

def jt(func):
    return lookup_jt(SYMS, func) - TEXT

vals = {}          # TGT name -> int
notes = {}         # TGT name -> source note

def put(key, val, note=''):
    vals[key] = val & 0xFFFFFFFFFFFFFFFF
    notes[key] = note

# ---- ashmem fops field offset inside miscdevice ----
fops_field = IMG.resolve_field_offset('ashmem_misc', 'ashmem_fops')
put('TGT_ASHMEM_MISC_FOPS_OFF', off('ashmem_misc') + fops_field,
    'miscdevice.fops @+0x%x' % fops_field)
put('TGT_ASHMEM_MISC_OFF', off('ashmem_misc'), 'ashmem_misc')
put('TGT_ASHMEM_FOPS_OFF', off('ashmem_fops'), 'ashmem_fops')

# ---- ashmem methods ----
put('TGT_ASHMEM_IOCTL_OFF', foff('ashmem_ioctl'))
put('TGT_ASHMEM_COMPAT_IOCTL_OFF', foff('compat_ashmem_ioctl'))
put('TGT_ASHMEM_MMAP_OFF', foff('ashmem_mmap'))
put('TGT_ASHMEM_OPEN_OFF', foff('ashmem_open'))
put('TGT_ASHMEM_RELEASE_OFF', foff('ashmem_release'))
put('TGT_ASHMEM_SHOW_FDINFO_OFF', foff('ashmem_show_fdinfo'))

# ---- configfs ----
put('TGT_CONFIGFS_READ_ITER_OFF', foff('configfs_read_file'))
put('TGT_CONFIGFS_BIN_WRITE_ITER_OFF', foff('configfs_write_bin_file'))

# ---- misc exported ----
put('TGT_COPY_SPLICE_READ_OFF', off('generic_file_splice_read'))
put('TGT_NOOP_LLSEEK_OFF', off('noop_llseek'))

# ---- kernel objects ----
put('TGT_INIT_TASK_OFF', off('init_task'))
put('TGT_ROOT_TASK_GROUP_OFF', off('root_task_group'))
put('TGT_INIT_CRED_OFF', off('init_cred'))
put('TGT_MEMSTART_ADDR_OFF', off('memstart_addr'))
put('TGT_MEM_SECTION_OFF', off('mem_section'))
put('TGT_MAX_PFN_OFF', off('max_pfn'))
put('TGT_MEMBLOCK_OFF', off('memblock'))
put('TGT_SECURITY_HOOK_HEADS_OFF', off('security_hook_heads'))
put('TGT_TASK_STRUCT_CACHEP_OFF', off('task_struct_cachep'))
put('TGT_CRED_JAR_SYM_OFF', off('cred_jar'))
put('TGT_MM_CACHEP_OFF', off('mm_cachep'))
put('TGT_SLAB_CACHES_OFF', off('slab_caches'))
put('TGT_CORE_PATTERN_OFF', off('core_pattern'))
put('TGT_RUNQUEUES_OFF', off('runqueues'))
put('TGT_PER_CPU_OFFSET_OFF', off('__per_cpu_offset'))
put('TGT_SELINUX_ENFORCING_OFF', off('selinux_state'))
put('TGT_SELINUX_STATE_OFF', off('selinux_state'))
put('TGT_SELINUX_AVC_OFF', off('selinux_avc'))
put('TGT_AUDIT_INITIALIZED_OFF', off('audit_initialized'))
put('TGT_AUDIT_ENABLED_OFF', off('audit_enabled'))
put('TGT_KMALLOC_CACHES_OFF', off('kmalloc_caches'))
put('TGT_ANON_PIPE_BUF_OPS_OFF', off('anon_pipe_buf_ops'))

# ---- SELinux in-struct offsets (from WLZ template, struct-layout invariant) ----
# These are offsets WITHIN selinux_state/avc structs, not absolute addresses.
put('TGT_SELINUX_POLICY_OFF', 0x50, 'struct offset (WLZ layout)')
put('TGT_AVC_SLOTS_OFF', 0x8, 'struct offset')
put('TGT_AVC_ACTIVE_NODES_OFF', 0x180c, 'struct offset')

# ---- kCFI jump tables ----
put('TGT_ASHMEM_IOCTL_JT_OFF', jt('ashmem_ioctl'))
put('TGT_ASHMEM_COMPAT_IOCTL_JT_OFF', jt('compat_ashmem_ioctl'))
put('TGT_ASHMEM_MMAP_JT_OFF', jt('ashmem_mmap'))
put('TGT_ASHMEM_OPEN_JT_OFF', jt('ashmem_open'))
put('TGT_ASHMEM_RELEASE_JT_OFF', jt('ashmem_release'))
put('TGT_ASHMEM_SHOW_FDINFO_JT_OFF', jt('ashmem_show_fdinfo'))
put('TGT_ASHMEM_LLSEEK_JT_OFF', jt('ashmem_llseek'))
put('TGT_CONFIGFS_READ_FILE_JT_OFF', jt('configfs_read_file'))
put('TGT_CONFIGFS_WRITE_BIN_FILE_JT_OFF', jt('configfs_write_bin_file'))
put('TGT_NOOP_LLSEEK_JT_OFF', jt('noop_llseek'))

# ---- KASLR slide ----
put('TGT_SLIDE_NFULNL_LOGGER_OFF', off('nfulnl_logger'))
put('TGT_SLIDE_LOGGERS_0_1_OFF', off('loggers') + 8)
put('TGT_SLIDE_SYSCTL_BOOTID_OFF', off('sysctl_bootid'))
rnd_field = IMG.resolve_field_offset('random_table', 'sysctl_bootid')
put('TGT_SLIDE_RANDOM_BOOT_ID_DATA_OFF', off('random_table') + rnd_field,
    'random_table[4].data @+0x%x' % rnd_field)

# cpu_possible_mask (actual symbol is __cpu_possible_mask)
put('TGT_CPU_POSSIBLE_MASK_OFF', off('__cpu_possible_mask'))
put('TGT_PANIC_ON_WARN_OFF', off('panic_on_warn'))

# ---- tracefs worker caller (capstone find bl schedule) ----
try:
    try:
        sd = IMG.disasm_find_bl_return('worker_thread', ['schedule'])
    except ValueError:
        sd = IMG.disasm_find_bl_return('worker_thread', ['__schedule'])
    wt = off('worker_thread')
    put('TGT_SLIDE_TRACEFS_WORKER_CALLER_OFF', wt + sd, 'worker_thread+0x%x' % sd)
except Exception as e:
    print('WARN tracefs worker caller:', e)

# SLIDE_TRACEFS_EVENT_ID is in target.h (not a TGT_ key)
try:
    eid = IMG.resolve_trace_event_id('event_sched_blocked_reason')
    print('TRACE_EVENT_ID=%d' % eid)
except Exception as e:
    print('WARN trace event id:', e)

# ---- expected TGT_ keys from target_rt.h (optional cross-check) ----
import os
_rt_hdr = os.path.join(os.path.dirname(__file__), '..', 'exploit', 'IonStack-HW', 'src', 'target_rt.h')
hdr = open(_rt_hdr).read().splitlines() if os.path.exists(_rt_hdr) else []
expected = re.findall(r'(TGT_[A-Z0-9_]+)\s*=\s*\d+', '\n'.join(hdr))

# write target.conf
with open('target.conf', 'w') as f:
    f.write('# NOH-AN00 4.2.0.196(C00E182R7P6) target offsets\n')
    f.write('# generated from firmware UPDATE.APP kernel Image, _text=0x%x\n' % TEXT)
    for k in sorted(vals):
        f.write('%s=0x%08x\n' % (k, vals[k]))
print('WROTE target.conf with', len(vals), 'keys, text_base=0x%x' % TEXT)
for k in sorted(vals):
    print('  %-38s 0x%08x  %s' % (k, vals[k], notes.get(k, '')))
