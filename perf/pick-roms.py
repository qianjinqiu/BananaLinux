# .ref/perf/pick-roms.py : the regression suite's games out of the owner's library (E:\Download\NDS: genre archives whose
# file names are GBK, and the extracted RPG folder), under ASCII names in .ref/roms/regress/ (they go to the handheld)
import os
import re
import shutil
import sys
import zipfile

BASE = r'E:\Download\NDS'
OUT = r'E:\bananaos\.ref\roms\regress'
os.makedirs(OUT, exist_ok=True)
# (ascii name, archive or None for the RPG folder, a pattern the game's name must contain)
GAMES = [
    ('mkds',       '10 赛车竞速RAC(Race Game).zip',              r'马里奥赛车DS'),
    ('nsmb',       '04 动作游戏ACT(Action Game).zip',           r'新超级马里奥兄弟'),
    ('zeldaph',    '02 动作角色扮演ARPG(Action RPG).zip',       r'幻影沙漏'),
    ('cvportrait', '04 动作游戏ACT(Action Game).zip',           r'废墟的肖像'),
    ('sonicrush',  '04 动作游戏ACT(Action Game).zip',           r'索尼克冲刺\(英\)'),
    ('layton1',    '05 冒险游戏AVG(Advanture Game).zip',        r'不可思议的小镇'),
    ('ouendan',    '17 音乐游戏MUG(Rhythm Game).zip',           r'应援团\(MUG\)'),
    ('mphunters',  '14 第一人称射击FPS(First Person Shooting).zip', r'初猎'),
    ('dq9',        None,                                        r'勇者斗恶龙9| Dragon Quest IX'),
    ('kirby',      '04 动作游戏ACT(Action Game).zip',           r'怪盗洛切团'),
]


def name_of(info):
    try:
        return info.filename.encode('cp437').decode('gbk')
    except Exception:
        return info.filename


for ascii_name, archive, pat in GAMES:
    dest = os.path.join(OUT, ascii_name + '.nds')
    if os.path.exists(dest) and os.path.getsize(dest) > 1024 * 1024:
        print(f'{ascii_name}: already there')
        continue
    found = None
    if archive is None:
        folder = os.path.join(BASE, '01 角色扮演RPG(Role Playing Game)')
        for f in os.listdir(folder):
            if f.lower().endswith('.nds') and re.search(pat, f, re.I):
                found = (os.path.join(folder, f), f)
                break
        if found:
            shutil.copyfile(found[0], dest)
    else:
        with zipfile.ZipFile(os.path.join(BASE, archive)) as z:
            for info in z.infolist():
                n = name_of(info)
                if not info.is_dir() and n.lower().endswith('.nds') and re.search(pat, n, re.I):
                    found = (info, n)
                    break
            if found:
                with z.open(found[0]) as src, open(dest, 'wb') as dst:
                    shutil.copyfileobj(src, dst)
    if not found:
        print(f'{ascii_name}: NOT FOUND ({pat})')
        sys.exit(1)
    print(f'{ascii_name}: {os.path.getsize(dest) / 1048576:6.1f} MB  <- {found[1]}')
