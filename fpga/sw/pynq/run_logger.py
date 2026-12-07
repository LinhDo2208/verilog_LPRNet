# -*- coding: utf-8 -*-
"""
run_logger.py - Ghi log moi lan chay script Python.

Dung trong script:
    import run_logger
    run_logger.start()          # goi 1 lan, cang som cang tot (sau sys.stdout.reconfigure neu co)

Tu do moi thu in ra man hinh (stdout + stderr, ke ca traceback khi loi) deu duoc ghi DONG THOI vao file
    <thu muc log>/<ten_script>_<YYYYmmdd_HHMMSS>.log
kem phan dau (thoi gian, lenh chay, thu muc, phien ban Python) va phan cuoi (thoi gian chay, ket qua OK/LOI).

Thu muc log mac dinh: thu muc 'logs' canh file run_logger.py nay
(co the doi bang bien moi truong LPRNET_LOG_DIR, hoac start(log_dir=...)).
Tat ghi log: dat bien moi truong LPRNET_NO_LOG=1.
"""
import atexit
import datetime
import os
import platform
import sys
import time
import traceback

_state = {}


class _Tee(object):
    """Ghi dong thoi ra luong goc (man hinh) va file log."""

    def __init__(self, stream, logfile):
        self._stream = stream
        self._log = logfile
        self.used = False             # da co gi in ra luong nay chua

    def write(self, data):
        if data:
            self.used = True
        try:
            self._stream.write(data)
        except Exception:
            pass
        try:
            self._log.write(data)
            self._log.flush()
        except Exception:
            pass
        return len(data)

    def flush(self):
        for s in (self._stream, self._log):
            try:
                s.flush()
            except Exception:
                pass

    def reconfigure(self, *args, **kwargs):
        if hasattr(self._stream, 'reconfigure'):
            self._stream.reconfigure(*args, **kwargs)

    def __getattr__(self, name):
        return getattr(self._stream, name)


def start(name=None, log_dir=None):
    """Bat dau ghi log cho script hien tai. Tra ve duong dan file log (hoac None neu bi tat)."""
    if _state or os.environ.get('LPRNET_NO_LOG'):
        return _state.get('path')
    if name is None:
        main = sys.modules.get('__main__')
        name = os.path.splitext(os.path.basename(getattr(main, '__file__', '') or 'python'))[0]
    if log_dir is None:
        log_dir = os.environ.get('LPRNET_LOG_DIR') or os.path.join(os.path.dirname(os.path.abspath(__file__)), 'logs')
    try:
        os.makedirs(log_dir, exist_ok=True)
        t0 = datetime.datetime.now()
        path = os.path.join(log_dir, '%s_%s.log' % (name, t0.strftime('%Y%m%d_%H%M%S')))
        n = 1
        while os.path.exists(path):                      # 2 lan chay trong cung 1 giay
            n += 1
            path = os.path.join(log_dir, '%s_%s_%d.log' % (name, t0.strftime('%Y%m%d_%H%M%S'), n))
        f = open(path, 'w', encoding='utf-8', errors='replace')
    except Exception as e:  # khong ghi duoc log thi van cho script chay binh thuong
        sys.stderr.write('[run_logger] Khong tao duoc file log: %s\n' % e)
        return None

    f.write('=' * 78 + '\n')
    f.write('Script     : %s\n' % name)
    f.write('Bat dau    : %s\n' % t0.strftime('%Y-%m-%d %H:%M:%S'))
    f.write('Lenh       : %s %s\n' % (os.path.basename(sys.executable), ' '.join(sys.argv)))
    f.write('Thu muc    : %s\n' % os.getcwd())
    f.write('Python     : %s (%s)\n' % (platform.python_version(), platform.platform()))
    f.write('=' * 78 + '\n')
    f.flush()

    _state.update(path=path, file=f, t0=time.time(), error=None,
                  stdout=sys.stdout, stderr=sys.stderr, hook=sys.excepthook)
    sys.stdout = _Tee(sys.stdout, f)
    sys.stderr = _Tee(sys.stderr, f)

    def _hook(etype, value, tb):
        _state['error'] = ''.join(traceback.format_exception_only(etype, value)).strip()
        _state['hook'](etype, value, tb)              # in traceback (ra man hinh + file qua _Tee)
    sys.excepthook = _hook
    atexit.register(_finish)
    print('[run_logger] Ghi log vao: %s' % path)
    return path


def _finish():
    f = _state.get('file')
    if f is None or f.closed:
        return
    try:
        sys.stdout.flush()
        sys.stderr.flush()
    except Exception:
        pass
    err_used = getattr(sys.stderr, 'used', False)
    sys.stdout, sys.stderr = _state['stdout'], _state['stderr']
    dt = time.time() - _state['t0']
    f.write('\n' + '=' * 78 + '\n')
    f.write('Ket thuc   : %s  (chay %.1f s)\n' % (datetime.datetime.now().strftime('%Y-%m-%d %H:%M:%S'), dt))
    if _state['error']:
        res = 'LOI - ' + _state['error']
    elif err_used:
        res = 'Ket thuc, CO thong bao tren stderr (canh bao hoac loi/SystemExit) - xem noi dung log o tren'
    else:
        res = 'OK'
    f.write('Ket qua    : %s\n' % res)
    f.write('=' * 78 + '\n')
    f.close()
