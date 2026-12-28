#!/usr/bin/env python3
"""
Batch HD Pose Upgrade (622 low-res -> HD Img2Img) & Expansion (+338 new HD poses -> 1,000 total)
for HappyCamera (Qushi), with Apple Vision verification, automatic retry, and checkpoint resume.
"""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading
import time

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Qushi" / "Resources"
POSES_JSON = RESOURCES / "Poses.json"
PROGRESS_FILE = ROOT / "验证" / "hd-1000-progress.json"
BACKUP_DIR = ROOT / "验证" / "backup-lowres-20261220"
PREPARE_BIN = Path("/tmp/qushi-prepare-pose-batch")

JSON_LOCK = threading.Lock()
QUOTA_STOP = threading.Event()


def is_quota_error(msg: str) -> bool:
    lower = msg.lower()
    return any(tok in lower for tok in ("accountquotaexceeded", "quotaexceeded", "quota exceeded", "rate limit", "http 429", "余额不足", "额度已用完", "额度不足"))


def build_new_pose_specs():
    """Return exactly 338 distinct, natural photography pose specs across everyday scenes (78 in 公园自然)."""
    specs = []

    def add_group(prefix, category, base_tags, items):
        for idx, (title, direction, people, orientation, prompt_en, extra_tags) in enumerate(items, start=1):
            specs.append({
                "id": f"{prefix}-{idx:03d}",
                "title": title,
                "category": category,
                "direction": direction,
                "people": people,
                "orientation": orientation,  # "portrait" or "landscape"
                "prompt_en": prompt_en,
                "tags": list(dict.fromkeys(base_tags + extra_tags)),
            })

    # 1. 公园自然 (+78 poses -> 80 total in Park & Nature!)
    park_subthemes = [
        # (sub_title_prefix, setting_en, poses_list)
        ("草坪野餐", "sunlit bright green park lawn on a beige linen picnic blanket with a woven basket, empty park background", [
            ("斜坐托腮笑", "侧身屈膝坐在野餐垫上，单手托腮微笑看镜头。", 1, "landscape", "sitting sideways with knees folded, resting chin lightly on one hand smiling warmly at camera", ["草坪", "野餐", "坐姿", "横拍"]),
            ("抱膝看远方", "双腿微曲抱膝坐在草坪垫上，侧颜望向阳光方向。", 1, "landscape", "sitting hugging knees gently, looking softly sideways into warm sunlight", ["草坪", "野餐", "侧颜", "横拍"]),
            ("手捧鲜花仰头", "盘腿坐在草坪上，双手轻捧一束野花微仰头迎光笑。", 1, "portrait", "sitting cross-legged holding a small bouquet of white daisies, tilting head slightly upward smiling", ["草坪", "野餐", "花束", "坐姿"]),
            ("单手撑地伸腿", "单手在身后轻撑野餐垫，双腿向斜前方自然伸展。", 1, "landscape", "leaning back slightly on one hand with legs extended diagonally, relaxed cheerful smile", ["草坪", "野餐", "伸腿", "横拍"]),
            ("翻书轻笑", "坐姿腿上摊开一本杂志或画册，低头浅笑自然抓拍。", 1, "portrait", "seated with an open magazine on lap, looking down with a gentle candid smile", ["草坪", "野餐", "书本", "坐姿"]),
            ("举杯野餐干杯", "坐于草地轻轻举起一杯柠檬水向镜头微笑示意。", 1, "portrait", "seated raising a glass of iced lemonade playfully toward the camera", ["草坪", "野餐", "饮品", "坐姿"]),
            ("草帽遮阳笑", "坐在草坪垫上双手轻提草帽遮住半边阳光露出笑眼。", 1, "portrait", "seated lifting a straw hat slightly above head to shade sunlight, joyful smile", ["草坪", "草帽", "坐姿"]),
            ("侧卧撑头看镜", "侧身轻卧在野餐垫上，单肘支地托脸松弛看镜头。", 1, "landscape", "reclining sideways propped on one elbow with cheek resting on palm, relaxed gaze at camera", ["草坪", "野餐", "横拍"]),
            ("递草莓互动", "坐在草坪前倾身体，单手举起一颗草莓朝镜头方向微笑。", 1, "portrait", "leaning gently forward holding a fresh strawberry toward camera with playful smile", ["草坪", "互动", "特写"]),
            ("抱草编包回眸", "坐在草地怀抱草编包，上身微转向镜头露出灿烂笑容。", 1, "portrait", "seated hugging a woven picnic bag, turning torso gently toward camera smiling", ["草坪", "野餐", "坐姿"]),
            ("双人野餐碰杯", "两位好友或伴侣对坐野餐垫，举杯轻碰相视大笑。", 2, "landscape", "two young people sitting facing each other on picnic blanket clinking glasses and laughing", ["草坪", "双人", "野餐", "横拍"]),
            ("双人草坪并坐", "两人并排屈膝坐在草坪垫上，头轻靠在一起看镜头。", 2, "landscape", "two young people sitting side by side leaning heads softly together smiling at camera", ["草坪", "双人", "合照", "横拍"]),
            ("双人草地比耶", "两人一前一后坐在草坪上，同时抬手比耶微笑。", 2, "portrait", "two young women sitting staggered on lawn both making cheerful V-signs at camera", ["草坪", "双人", "比耶"]),
            ("草地站立张臂", "站在开阔阳光草坪中央，自然张开双臂感受微风。", 1, "portrait", "standing in open sunlit meadow with both arms open wide in carefree pose, full body", ["草坪", "全身", "站姿"]),
        ]),
        ("花海树影", "sunlit blooming park flower garden with lush green foliage and dappled light, empty background", [
            ("轻嗅花香侧颜", "站立于花丛旁微低头轻嗅花香，一只手轻扶枝叶。", 1, "portrait", "standing beside blooming flowers leaning softly to smell blossoms, one hand near stem", ["花丛", "侧颜", "半身"]),
            ("花枝遮眼微笑", "手持一小枝花轻放眼侧，露出温柔笑眼看镜头。", 1, "portrait", "holding a small blooming twig lightly near cheek and eye, warm smile at camera", ["花丛", "特写", "半身"]),
            ("背靠花墙抱臂", "轻靠花墙站立，双手自然交叠身前、微歪头看镜头。", 1, "portrait", "standing casually in front of flower hedge with arms loosely folded, head tilted smiling, full body", ["花墙", "全身", "站姿"]),
            ("花间提裙转身", "站在花径旁双手轻提裙摆，优雅转身回头笑。", 1, "portrait", "holding hem of flowing dress lightly while turning back toward camera beside flowerbed, full body", ["花海", "裙摆", "全身", "回眸"]),
            ("蹲姿与花同框", "在矮花丛旁轻蹲侧身，单手托腮微笑与花齐平。", 1, "portrait", "crouching gracefully beside low blooming flowers, resting chin on hand smiling at camera", ["花丛", "蹲姿", "全身"]),
            ("树影斑驳抬手", "站在阳光穿过树叶的光斑中，轻抬手接住一缕阳光。", 1, "portrait", "standing in dappled tree sunlight lifting one hand up playfully toward sunbeam", ["树影", "光斑", "半身"]),
            ("倚靠大树回看", "侧身轻倚公园大树树干，单脚微勾回头看镜头。", 1, "portrait", "leaning shoulder casually against a park tree trunk, one foot bent back, smiling over shoulder, full body", ["树影", "倚树", "全身"]),
            ("树下仰望微风", "站在高大绿树下微仰头闭眼感受清风，双手背在身后。", 1, "portrait", "standing under tall green tree with hands clasped behind back, tilting face gently up into breeze, full body", ["树下", "全身", "氛围"]),
            ("手捧落花低笑", "双手在胸前捧着几片花瓣，低头温柔浅笑。", 1, "portrait", "cupping flower petals in both hands at chest height looking down with serene smile", ["花瓣", "半身", "温柔"]),
            ("花海举手比心", "站在成片花丛前，双手高举过头比出大爱心。", 1, "portrait", "standing before blooming flower field raising both arms overhead to form a big heart, full body", ["花海", "比心", "全身"]),
            ("双人花丛对视", "两人立于花径两侧，微笑对视自然抓拍。", 2, "portrait", "two young people standing facing each other beside blooming park flowers smiling warmly, full body", ["花海", "双人", "情侣"]),
            ("树荫下扶帽笑", "站在树荫光影里，单手轻扶草帽檐、另手插裙袋微笑。", 1, "portrait", "standing in dappled shade holding straw hat brim with one hand, smiling cheerfully, full body", ["树荫", "草帽", "全身"]),
            ("花丛旁插腰站", "站在绣球/蔷薇花丛侧前方，单手叉腰微侧身显修长。", 1, "portrait", "standing three-quarter beside blooming hydrangeas with one hand on hip, confident bright smile, full body", ["花丛", "全身", "叉腰"]),
            ("绿植前比耶眨眼", "站在清新绿叶背景前，俏皮眨眼单手比耶。", 1, "portrait", "standing in front of lush sunlit green leaves giving a playful wink and peace sign near cheek", ["绿植", "半身", "俏皮"]),
        ]),
        ("林荫步道", "quiet sunlit tree-lined park walking path with lush green canopy, zero pedestrians", [
            ("慢走自然挥手", "沿林荫小道迎面迈步，抬起一只手向镜头打招呼。", 1, "portrait", "walking naturally forward along sunlit tree-lined path waving one hand warmly at camera, full body", ["步道", "走路", "全身", "挥手"]),
            ("背影举手回眸", "沿小道向前走几步，举手轻扬并回头露出灿烂笑。", 1, "portrait", "walking away along park pathway, glancing back happily over shoulder while raising one hand, full body", ["步道", "背影", "回眸", "全身"]),
            ("提包大步侧走", "手提帆布包横穿步道，抓拍自然大步流星瞬间。", 1, "landscape", "walking briskly across tree-lined park path holding canvas tote bag, candid stride looking sideways, full body", ["步道", "抓拍", "横拍", "全身"]),
            ("双手背身漫步", "双手轻背身后漫步小径，歪头微笑面向镜头。", 1, "portrait", "strolling slowly with hands behind back, tilting head with sweet smile at camera, full body", ["步道", "漫步", "全身"]),
            ("扶发迎光站立", "停在林荫光柱中，单手轻拂发丝侧身望向镜头。", 1, "portrait", "pausing in sunlit park avenue gently brushing hair with one hand, full body", ["步道", "逆光", "全身"]),
            ("轻跳抓拍活力", "在空旷步道上轻盈跃起一小步，抓拍元气满满瞬间。", 1, "portrait", "doing a small joyful mid-air hop on empty park path with arms lifted lightly, full body", ["步道", "活力", "抓拍", "全身"]),
            ("撑透明伞漫步", "在林荫小道手持透明晴雨伞轻靠肩头微笑。", 1, "portrait", "holding a clear umbrella resting lightly over shoulder while walking along sunlit green park path, full body", ["步道", "晴雨伞", "全身"]),
            ("回头递花束", "走在前方手持花束，回身朝镜头递出花束微笑。", 1, "portrait", "walking slightly ahead turning back to offer a small flower bouquet toward camera, full body", ["步道", "花束", "回眸"]),
            ("单脚轻点地面", "立于小径中央，前脚尖轻点地面、双臂自然打开。", 1, "portrait", "standing on park walkway pointing one toe forward playfully with relaxed open posture, full body", ["步道", "站姿", "全身"]),
            ("双人林荫牵手走", "两人牵手沿林荫道迎面走来，自然聊天大笑。", 2, "portrait", "young couple walking hand in hand down sunlit park tree path laughing together, full body", ["步道", "双人", "牵手", "情侣"]),
            ("双人林荫背影走", "两人并肩牵手沿步道向前走，留出浪漫背影纵深。", 2, "portrait", "young couple walking away hand in hand down tree-lined avenue, romantic back-three-quarter view, full body", ["步道", "双人", "背影"]),
            ("三人林荫并排走", "三位好友手挽手并排走在公园大道上开怀大笑。", 3, "landscape", "three young friends walking abreast linking arms along wide sunlit park pathway laughing, full body", ["步道", "三人", "合照", "横拍"]),
        ]),
        ("公园长椅", "classic sunlit wooden park bench surrounded by green trees, empty park", [
            ("长椅交腿侧坐", "坐在木质长椅上，双腿优雅交叠向一侧、单手搭椅背。", 1, "portrait", "sitting sideways on wooden park bench with legs crossed gracefully, one arm resting on bench backrest, full body", ["长椅", "坐姿", "全身"]),
            ("长椅双手托腮", "端坐长椅中央身体微前倾，双手托腮甜美看镜头。", 1, "portrait", "sitting centered on park bench leaning forward with elbows on knees and chin in hands smiling, full body", ["长椅", "坐姿", "托腮"]),
            ("长椅仰头晒太阳", "舒展靠在长椅椅背上，闭眼仰头享受温暖午后阳光。", 1, "landscape", "leaning comfortably back on wooden park bench tilting face toward warm afternoon sun with peaceful smile", ["长椅", "阳光", "横拍"]),
            ("长椅侧坐看书", "坐在长椅一端手捧书本阅读，留出另一侧绿意留白。", 1, "landscape", "seated on one end of wooden park bench reading a paperback book, calm side-three-quarter view", ["长椅", "看书", "横拍"]),
            ("长椅回头靠背", "反坐在长椅上或侧趴椅背，下巴轻搭手臂回头笑。", 1, "portrait", "resting forearms along top of wooden park bench backrest looking warmly toward camera", ["长椅", "半身", "回眸"]),
            ("长椅伸展双臂", "坐在长椅上高举双臂伸个惬意懒腰，面向阳光微笑。", 1, "landscape", "sitting on park bench stretching both arms overhead happily in golden sunlight, full body", ["长椅", "伸展", "横拍"]),
            ("长椅抱包歪头", "怀抱托特包坐在长椅上，歪头微笑自然松弛。", 1, "portrait", "sitting on park bench hugging tote bag on lap, tilting head with friendly smile, full body", ["长椅", "坐姿", "全身"]),
            ("长椅举咖啡微笑", "坐在长椅上手持外带咖啡杯轻举示意，松弛日常感。", 1, "portrait", "sitting casually on park bench holding a takeaway coffee cup smiling at camera", ["长椅", "咖啡", "坐姿"]),
            ("双人长椅靠肩坐", "两人并肩坐在公园长椅上，一人头轻靠另一人肩头。", 2, "landscape", "young couple sitting close on wooden park bench, her head resting gently on his shoulder, full body", ["长椅", "双人", "情侣", "横拍"]),
            ("双人长椅背对背", "两位闺蜜坐在长椅上背靠背微笑看镜头，构图对称。", 2, "landscape", "two young women best friends sitting back-to-back on park bench smiling happily toward camera", ["长椅", "双人", "闺蜜", "横拍"]),
            ("双人长椅共享耳机", "两人坐在长椅上头微靠拢分享音乐，自然对视微笑。", 2, "landscape", "couple sitting closely on park bench leaning heads together sharing wired earbuds and smiling", ["长椅", "双人", "情侣", "横拍"]),
            ("长椅起立瞬间", "单手轻撑长椅扶手起身向前看，抓拍灵动姿态。", 1, "portrait", "standing up lightly from wooden park bench with one hand on armrest looking cheerfully at camera, full body", ["长椅", "全身", "抓拍"]),
        ]),
        ("湖畔栈桥", "sunlit peaceful park lakeside wooden boardwalk and railing with sparkling water behind, empty background", [
            ("湖畔凭栏远眺", "双手轻搭湖边木栏杆，侧身望向波光粼粼的湖面。", 1, "portrait", "leaning lightly on lakeside wooden railing in three-quarter profile gazing over sparkling lake water, full body", ["湖边", "栏杆", "全身"]),
            ("湖畔靠栏回头笑", "背靠湖边栏杆，双肘向后轻撑，面向镜头轻松微笑。", 1, "portrait", "leaning back casually against lakeside railing with elbows resting on top rail smiling brightly, full body", ["湖边", "栏杆", "全身"]),
            ("栈桥中央展开臂", "站在伸向湖面的木栈桥中央，侧身展开双臂迎风。", 1, "landscape", "standing on lakeside wooden pier opening arms gently to breeze with wide sparkling water behind, full body", ["栈桥", "湖边", "横拍"]),
            ("湖畔台阶斜坐", "坐在湖边石阶上，一腿曲起一腿自然放下看镜头。", 1, "portrait", "sitting on sunlit stone steps by park lake with one knee raised and relaxed smile, full body", ["湖边", "台阶", "坐姿"]),
            ("湖面逆光抬手挡光", "站在金色湖面逆光前，单手轻抬遮挡额前阳光微笑。", 1, "portrait", "standing by golden backlit lake raising one hand gracefully to shield eyes from sun with warm smile", ["湖边", "逆光", "半身"]),
            ("柳树湖畔轻扶枝", "站在湖边垂柳下，单手轻触柳条回眸微笑。", 1, "portrait", "standing beneath lakeside willow branches lightly touching a green willow frond looking at camera, full body", ["湖边", "柳树", "全身"]),
            ("栈桥蹲姿看水", "在湖边木栈桥轻蹲，侧头向镜头绽放治愈笑容。", 1, "portrait", "crouching near edge of wooden lakeside boardwalk turning face toward camera with bright smile, full body", ["栈桥", "蹲姿", "全身"]),
            ("湖畔双人并肩看水", "两人并肩倚靠湖边栏杆，一人指向湖面远方互动。", 2, "landscape", "couple standing side by side at park lake railing, one pointing gently across water smiling together", ["湖边", "双人", "情侣", "横拍"]),
            ("栈桥双人牵手跑", "两人牵手沿湖畔木栈桥轻快奔跑抓拍。", 2, "landscape", "two young people jogging hand in hand along lakeside wooden boardwalk laughing candidly, full body", ["栈桥", "双人", "奔跑", "横拍"]),
            ("湖畔剪影比心", "夕阳湖畔侧身站立，单手或双手比出小爱心。", 1, "portrait", "standing at golden sunset park lakeside making a cute finger heart smiling warmly, full body", ["湖边", "夕阳", "比心"]),
        ]),
        ("公园互动与逆光", "golden hour sunlit open park meadow with warm backlight and soft trees, empty background", [
            ("逆光奔跑回眸", "在夕阳草地上轻快慢跑，回头露出灿烂大笑。", 1, "landscape", "jogging lightly across golden hour park meadow glancing back joyfully at camera, full body", ["逆光", "奔跑", "横拍", "全身"]),
            ("夕阳举花剪影", "逆光站立草地上，高举一束向日葵或野花向天空。", 1, "portrait", "standing in warm sunset meadow holding a bright sunflower up high toward golden sky smiling, full body", ["逆光", "举花", "全身"]),
            ("草地旋转裙摆", "在开阔公园草坪轻盈旋转，抓拍自然飞扬裙摆与笑容。", 1, "portrait", "twirling gently in flowing sundress on sunlit park lawn with joyful expression, full body", ["逆光", "旋转", "全身"]),
            ("落叶抛洒抓拍", "站在金秋树下轻捧落叶微笑（不遮挡脸部），充满季节感。", 1, "portrait", "standing under sunlit autumn park trees holding golden leaves lightly near chest smiling brightly, full body", ["落叶", "秋日", "全身"]),
            ("逆光双手比框", "站在金色阳光里，双手比出相机取景框俏皮看镜头。", 1, "portrait", "standing in warm park backlight framing own smiling face with hands in a playful rectangle gesture", ["逆光", "手势", "半身"]),
            ("夕阳背手侧身笑", "金光洒满肩头，双手轻背身后侧身回看镜头。", 1, "portrait", "standing in golden park sunset with hands behind back turning head toward camera smiling softly, full body", ["逆光", "全身", "侧身"]),
            ("情侣草地牵手转圈", "男生轻牵女生手在草坪上微笑互动，充满电影感。", 2, "landscape", "young couple holding hands spinning playfully in sunlit golden park meadow laughing, full body", ["情侣", "草坪", "双人", "横拍"]),
            ("情侣公园背影比心", "两人并肩站在草地夕阳中，共同抬手比出一个大心。", 2, "portrait", "couple standing side by side in sunset meadow lifting arms together to form a heart, full body", ["情侣", "双人", "比心"]),
            ("情侣草坪额头轻抵", "两人在温暖公园草地站立面对面，温柔微笑对视。", 2, "portrait", "couple standing close facing each other in sunlit park smiling warmly, full body", ["情侣", "双人", "对视"]),
            ("闺蜜草坪齐步跳", "两位好友牵手在草坪上同步轻跃抓拍活力感。", 2, "landscape", "two female best friends holding hands doing a synchronized cheerful little jump on sunny park lawn, full body", ["闺蜜", "双人", "活力", "横拍"]),
            ("闺蜜背靠背插兜", "两位好友在公园草坪背靠背站立，双手插兜酷飒微笑。", 2, "portrait", "two female best friends standing back to back on sunny park lawn with hands in pockets smiling confidently, full body", ["闺蜜", "双人", "全身"]),
            ("闺蜜草地叠手笑", "两人面对面坐在草地上伸手击掌大笑。", 2, "landscape", "two female best friends sitting facing each other on sunny lawn giving a playful high-five laughing", ["闺蜜", "双人", "坐姿", "横拍"]),
            ("亲子草地牵手走", "父母与孩子在阳光草地上牵手前行微笑。", 2, "portrait", "young mother and young child walking hand in hand across sunlit green park grass smiling happily, full body", ["亲子", "双人", "草坪"]),
            ("亲子公园举高互动", "家长蹲在草地与孩子平视击掌微笑，温馨有爱。", 2, "landscape", "young parent crouching on sunny park lawn giving a joyful high-five to young child, full body", ["亲子", "双人", "互动", "横拍"]),
            ("公园骑行扶车笑", "在林荫道旁单手扶着复古单车车把，侧身微笑站立。", 1, "portrait", "standing beside a vintage cream bicycle on sunlit park lane with one hand on handlebar smiling warmly, full body", ["单车", "全身", "清新"]),
            ("公园抱抱气球笑", "手持两只浅色气球立于绿草坪，抬头俏皮微笑。", 1, "portrait", "standing on bright park grass holding two pastel balloons cheerfully smiling at camera, full body", ["气球", "全身", "俏皮"]),
        ]),
    ]
    park_items = []
    for sub_name, setting, entries in park_subthemes:
        for t, d, ppl, ori, p_en, etags in entries:
            park_items.append((f"{sub_name}·{t}", d, ppl, ori, f"{p_en}, in a {setting}", etags))
    assert len(park_items) == 78, f"Expected 78 park items, got {len(park_items)}"
    add_group("park-hd", "公园自然", ["公园", "自然", "户外"], park_items)

    # Helper to generate rich diverse sets cleanly across the remaining 10 scenes (total = 260)
    def generate_scene_matrix(prefix, category, base_tags, settings, poses, limit):
        items = []
        idx = 0
        for p_title, p_dir, ppl, ori, p_en, p_tags in poses:
            for s_name, s_en, s_tag in settings:
                if idx >= limit:
                    break
                items.append((
                    f"{s_name}{p_title}",
                    p_dir,
                    ppl,
                    ori,
                    f"{p_en}, at {s_en}",
                    p_tags + [s_tag],
                ))
                idx += 1
            if idx >= limit:
                break
        assert len(items) == limit, f"{prefix}: expected {limit}, got {len(items)}"
        add_group(prefix, category, base_tags, items)

    # 2. 情侣约会 (+40)
    generate_scene_matrix(
        "couple-hd", "情侣约会", ["情侣", "约会", "双人"],
        settings=[
            ("街角", "a quiet sunlit European-style street corner with warm walls, zero bystanders", "街拍"),
            ("日落江畔", "a golden hour riverside promenade with soft sunset glow, empty background", "日落"),
            ("复古书店", "a bright minimalist bookstore aisle with warm wood shelves, empty", "室内"),
            ("露台", "a cozy sunlit rooftop cafe terrace with clean skyline bokeh, empty", "露台"),
        ],
        poses=[
            ("并肩牵手走", "两人牵手并肩迎面迈步，自然微笑看镜头。", 2, "portrait", "East Asian young couple walking side by side holding hands toward camera smiling brightly, full body", ["牵手", "全身"]),
            ("侧身温柔对视", "两人面对面站立相距半步，微笑对视充满爱意。", 2, "portrait", "young couple standing facing each other half a step apart smiling warmly into each other's eyes, full body", ["对视", "全身"]),
            ("轻揽肩头微笑", "男生轻揽女生肩头并排站立，两人一同看向镜头微笑。", 2, "portrait", "young boyfriend placing arm gently around girlfriend's shoulder standing side by side smiling at camera, full body", ["拥抱", "全身"]),
            ("背后轻拥笑", "男生从后方轻环女生肩侧站立，两人头靠在一起微笑。", 2, "portrait", "young couple standing close with him slightly behind resting chin near her shoulder, both smiling warmly", ["拥抱", "甜蜜"]),
            ("牵手大步回眸", "女生在前半步牵手拉着伴侣，两人同时回头看镜头。", 2, "landscape", "couple holding hands mid-stride turning together toward camera with joyful smiles, full body", ["回眸", "横拍"]),
            ("一坐一站互动", "一人坐着抬头微笑，另一人站在身旁俯身轻笑。", 2, "portrait", "one partner seated on low bench looking up smiling while the other stands beside leaning gently down", ["一坐一站", "互动"]),
            ("共同比心合照", "两人并肩站立，各自抬起一臂共同拼出爱心。", 2, "portrait", "couple standing close together raising outer arms to form a big heart shape laughing, full body", ["比心", "全身"]),
            ("并坐轻靠肩", "两人并排坐下，头轻靠在对方肩头松弛看镜头。", 2, "landscape", "couple sitting side by side comfortably with her head resting lightly on his shoulder smiling", ["坐姿", "横拍"]),
            ("举饮品碰杯", "两人手持咖啡或冷饮轻碰杯子，相视而笑。", 2, "landscape", "couple holding iced drinks clinking cups playfully while smiling warmly, waist-up medium shot", ["碰杯", "半身"]),
            ("酷飒插兜同框", "两人肩并肩站立各自插兜，自然望向镜头拍出杂志感。", 2, "portrait", "stylish young couple standing shoulder to shoulder with hands in pockets smiling calmly, full body", ["杂志感", "全身"]),
        ],
        limit=40,
    )

    # 3. 咖啡探店 (+32)
    generate_scene_matrix(
        "cafe-hd", "咖啡探店", ["咖啡馆", "探店", "氛围"],
        settings=[
            ("窗边", "a sunlit minimalist cream-toned coffee shop beside large glass window, empty cafe", "窗边"),
            ("木桌", "a warm vintage wooden coffee table inside a quiet Japanese-style cafe, empty", "室内"),
            ("店门", "the charming cream facade entrance of an independent artisan coffee shop, empty street", "室外"),
            ("露台", "a bright outdoor cafe patio with green potted plants, empty", "露台"),
        ],
        poses=[
            ("手捧拿铁微笑", "坐姿双手轻捧温热拿铁，自然微笑直视镜头。", 1, "portrait", "young East Asian woman seated holding a ceramic latte cup with both hands smiling warmly at camera", ["拿铁", "坐姿"]),
            ("单手托腮侧看", "手肘轻撑桌面单手托腮，侧脸望向窗外光影。", 1, "portrait", "young woman leaning elbow on cafe table resting cheek on palm gazing softly sideways", ["托腮", "侧颜"]),
            ("轻搅咖啡低笑", "一只手轻握小勺搅拌咖啡，低头温柔浅笑抓拍。", 1, "portrait", "young woman seated gently stirring coffee cup with small spoon, looking down with candid smile", ["抓拍", "半身"]),
            ("手拿冰美式站立", "手握透明冰美式站在店外，单脚微前倾自然微笑。", 1, "portrait", "young woman standing casually holding an iced coffee cup smiling at camera, full body", ["全身", "站姿"]),
            ("翻阅杂志抬头", "摊开桌面杂志轻翻一页，抬头对镜头露出浅笑。", 1, "landscape", "young woman seated at cafe table with open magazine looking up at camera with gentle smile", ["杂志", "横拍"]),
            ("举甜品叉互动", "拿起小叉品尝蛋糕甜品，俏皮看向镜头微笑。", 1, "portrait", "young woman holding a small dessert fork beside a slice of cake smiling cheerfully at camera", ["甜品", "半身"]),
            ("交腿倚桌坐姿", "侧坐木椅双腿自然交叉，单手轻搭桌面显气质。", 1, "portrait", "young woman sitting sideways on wooden cafe chair with legs crossed and relaxed posture, full body", ["坐姿", "全身"]),
            ("双人探店同框", "两位好友坐在咖啡桌旁手捧饮品并肩微笑。", 2, "landscape", "two young women best friends sitting together at bright cafe table holding coffee cups smiling", ["双人", "合照", "横拍"]),
        ],
        limit=32,
    )

    # 4. 街头街拍 (+36)
    generate_scene_matrix(
        "street-hd", "街头街拍", ["街拍", "Citywalk", "全身"],
        settings=[
            ("红砖墙", "a sunlit warm brick and cream plaster city street corner, zero pedestrians", "砖墙"),
            ("林荫街", "an empty tree-lined urban boulevard in crisp golden afternoon light", "林荫"),
            ("复古橱窗", "the exterior of a stylish vintage boutique storefront window, empty sidewalk", "橱窗"),
            ("城市台阶", "wide minimalist stone steps of a modern art plaza in soft daylight, empty", "台阶"),
        ],
        poses=[
            ("自然迈步抓拍", "迎面迈开轻松步伐，单手轻提包袋自然看镜头。", 1, "portrait", "chic East Asian woman walking naturally toward camera holding shoulder bag, candid full-body stride", ["走路", "抓拍"]),
            ("单手插兜倚靠", "轻靠背景单手插兜，另一手自然垂放、一膝微屈。", 1, "portrait", "woman leaning casually with one hand in pocket and one knee softly bent, confident smile, full body", ["插兜", "站姿"]),
            ("扶墨镜酷飒笑", "单手轻推墨镜框看向镜头，微侧身显利落线条。", 1, "portrait", "woman standing three-quarter lifting one hand to touch sunglasses frame smiling coolly, full body", ["墨镜", "酷飒"]),
            ("回头扬手拂发", "侧身前行中回头微笑，抬起一只手轻拂耳畔发丝。", 1, "portrait", "woman turning back over shoulder smiling while lifting one hand lightly near hair, full body", ["回眸", "拂发"]),
            ("双手抱臂微仰", "正面微侧双手轻松抱臂，下巴微抬展现松弛御姐感。", 1, "portrait", "woman standing with arms folded loosely and slight confident tilt of head, full body", ["抱臂", "御姐"]),
            ("斜坐台阶伸腿", "坐在石阶上双腿向斜下方延伸，单手轻撑台阶微笑。", 1, "portrait", "woman sitting casually on sunlit stone steps with legs angled gracefully, smiling at camera, full body", ["台阶", "坐姿"]),
            ("举花束侧身走", "手捧牛皮纸鲜花束轻快走过街角，侧头看向镜头。", 1, "portrait", "woman carrying a kraft-paper flower bouquet walking past street corner glancing warmly at camera, full body", ["花束", "走路"]),
            ("双手插兜大步走", "双手插进外套口袋大步横穿画面，胶片抓拍质感。", 1, "landscape", "woman walking across empty sunlit street with both hands in coat pockets laughing candidly, full body", ["横拍", "抓拍"]),
            ("轻扶帽檐站立", "头戴鸭舌帽或贝雷帽，单手轻扶帽檐微笑看镜头。", 1, "portrait", "woman wearing stylish beret or cap touching brim lightly with one hand smiling, full body", ["帽子", "站姿"]),
        ],
        limit=36,
    )

    # 5. 海边度假 (+26)
    generate_scene_matrix(
        "beach-hd", "海边度假", ["海边", "度假", "沙滩"],
        settings=[
            ("晴日沙滩", "a quiet sunlit sandy beach with turquoise ocean waves and blue sky, zero other beachgoers", "沙滩"),
            ("日落海岸", "a golden hour sunset shoreline with warm orange reflections on shallow water, empty beach", "日落"),
        ],
        poses=[
            ("踏浪提裙回眸", "赤脚立于浅浪边轻提长裙裙摆，回头灿烂大笑。", 1, "portrait", "young woman barefoot at shallow ocean edge holding dress hem lightly turning back laughing, full body", ["踏浪", "回眸", "全身"]),
            ("举草帽迎风笑", "单手高举草帽面向海风微笑，裙摆自然舒展。", 1, "portrait", "young woman lifting straw sunhat high into sea breeze with bright smile, full body", ["草帽", "全身"]),
            ("沙滩侧坐抱膝", "坐在细腻沙滩上双腿轻曲抱膝，侧颜望向大海。", 1, "landscape", "young woman sitting on smooth sand hugging knees gently looking toward ocean horizon, full body", ["坐姿", "横拍"]),
            ("海边奔跑展开臂", "沿海岸线轻快奔跑，双臂自由展开充满度假感。", 1, "landscape", "young woman running carefree along empty beach shoreline with arms open smiling, full body", ["奔跑", "横拍"]),
            ("侧身扶发望海", "面对大海站立三七分侧身，单手轻拢被风吹起的长发。", 1, "portrait", "young woman standing side-profile by ocean gently holding windblown hair with one hand, full body", ["侧身", "氛围"]),
            ("单脚抬起俏皮站", "立于海滩正面微笑，轻轻向后抬起一只小腿俏皮比耶。", 1, "portrait", "young woman standing playfully on sand bending one leg back slightly making a cheerful peace sign, full body", ["俏皮", "比耶"]),
            ("躺椅墨镜松弛坐", "靠在白色海滨木躺椅上，单手轻搭扶手微笑看镜头。", 1, "landscape", "young woman relaxing on white wooden beach lounge chair smiling calmly toward camera, full body", ["躺椅", "横拍"]),
            ("手托夕阳借位", "面向镜头微笑，单手平伸在侧方呈现接住阳光的舒展姿态。", 1, "portrait", "young woman extending one palm gently out to the side as if catching golden sunlight, full body", ["借位", "阳光"]),
            ("沙滩写意跪坐", "在浅滩边轻跪坐，双手轻撑沙面抬头温柔微笑。", 1, "portrait", "young woman kneeling gracefully on clean sand resting hands lightly beside knees smiling warmly, full body", ["坐姿", "温柔"]),
            ("海边回眸比心", "面向海面轻转上身，单手在脸侧比出小爱心。", 1, "portrait", "young woman turning upper body back from sea making a cute finger heart near cheek, full body", ["比心", "回眸"]),
            ("拿着椰青微笑", "双手抱着一颗清新椰青站在海岸边开心微笑。", 1, "portrait", "young woman holding a fresh tropical coconut with straw standing on sunny beach smiling brightly, full body", ["度假", "道具"]),
            ("双人海边牵手走", "两位好友或伴侣赤脚沿海岸线牵手漫步大笑。", 2, "landscape", "two young people walking barefoot hand in hand along empty sunlit shoreline laughing, full body", ["双人", "牵手", "横拍"]),
            ("双人海边背影举手", "两人面向大海并肩站立，同时举起双手欢呼。", 2, "landscape", "two young people standing side by side facing ocean raising hands joyfully, full body", ["双人", "背影", "横拍"]),
        ],
        limit=26,
    )

    # 6. 夜景氛围 (+30)
    generate_scene_matrix(
        "night-hd", "夜景氛围", ["夜景", "氛围", "CCD"],
        settings=[
            ("霓虹街角", "a quiet evening street corner with warm golden and blue bokeh neon lights, subject clearly illuminated by soft warm streetlamp", "霓虹"),
            ("天台灯火", "an empty night rooftop terrace overlooking soft bokeh city skyline lights, subject softly lit by warm string lights", "城市灯火"),
            ("夜晚餐吧", "a cozy evening outdoor bistro with glowing fairy lights bokeh, subject well lit by warm table lamp", "餐吧"),
        ],
        poses=[
            ("暖光回眸浅笑", "在暖色夜景光晕中侧身回头看镜头，眼神柔和。", 1, "portrait", "young East Asian woman well-lit by warm evening light turning back over shoulder smiling gently, three-quarter body", ["回眸", "半身"]),
            ("轻倚栏杆托腮", "手肘轻搭栏杆、单手托腮，背后留出大片城市光斑。", 1, "portrait", "young woman leaning elbows on terrace railing resting chin on palm against bokeh night skyline", ["栏杆", "托腮"]),
            ("夜间闪光直出感", "正面轻松站立单手插兜，复古 CCD 闪光直出氛围。", 1, "portrait", "young woman standing relaxed with one hand in pocket illuminated by soft on-camera flash aesthetic at night, full body", ["CCD", "全身"]),
            ("微风拂发侧颜", "站在夜灯下轻抬手拢发，留出温柔侧颜轮廓。", 1, "portrait", "young woman lifting one hand to brush hair gently under warm golden evening glow, medium shot", ["侧颜", "拂发"]),
            ("手捧热饮暖手", "双手捧着一杯温热饮品贴近下巴，治愈暖调夜景。", 1, "portrait", "young woman holding a warm takeaway cup near chin smiling softly under glowing night lights", ["热饮", "治愈"]),
            ("举杯微醺微笑", "轻举一杯气泡饮品面向镜头微笑，背景串灯虚化。", 1, "portrait", "young woman raising a sparkling glass gently near shoulder smiling warmly with fairy light bokeh behind", ["举杯", "半身"]),
            ("倚墙抱臂酷飒", "背靠夜晚暖光墙面轻松抱臂，微侧头展现电影主角感。", 1, "portrait", "young woman leaning against warm-lit evening wall with arms loosely folded smiling subtly, full body", ["电影感", "全身"]),
            ("夜晚漫步抓拍", "沿着暖黄路灯街道向前迈步，回头自然浅笑。", 1, "portrait", "young woman walking along empty warm-lit evening sidewalk looking back warmly at camera, full body", ["走路", "全身"]),
            ("双手比耶俏皮笑", "夜晚灯光下双手在脸侧俏皮比耶，胶片感十足。", 1, "portrait", "young woman making cheerful V-signs beside cheeks with bright joyful smile in warm evening light", ["比耶", "俏皮"]),
            ("双人夜景并肩笑", "两人并肩站在夜晚灯火背景前微笑靠拢同框。", 2, "landscape", "young couple standing close side by side smiling brightly against warm bokeh night city lights", ["双人", "合照", "横拍"]),
        ],
        limit=30,
    )

    # 7. 室内居家 (+26)
    generate_scene_matrix(
        "home-hd", "室内居家", ["居家", "室内", "温柔"],
        settings=[
            ("落地窗", "a bright minimalist cream apartment beside sheer sunlit floor-to-ceiling curtains", "窗边"),
            ("暖色客厅", "a clean cozy Nordic-style sunlit living room with cream fabric sofa and indoor plants", "客厅"),
        ],
        poses=[
            ("窗边逆光回眸", "站在透光白纱帘旁，侧身轻抓窗帘回头微笑。", 1, "portrait", "young woman standing beside sunlit sheer white curtains lightly holding curtain edge smiling back, full body", ["窗帘", "回眸"]),
            ("沙发抱枕斜靠", "坐在浅色沙发上怀抱软枕，双腿微蜷看向镜头。", 1, "landscape", "young woman sitting cozily on cream sofa hugging a soft cushion with legs tucked sideways smiling", ["沙发", "横拍"]),
            ("地毯盘腿阅读", "坐在米色地毯上盘腿翻阅画册，阳光洒在肩头。", 1, "landscape", "young woman sitting cross-legged on sunlit beige rug reading an art book with soft smile", ["地毯", "横拍"]),
            ("手捧马克杯微笑", "站立或坐在窗边双手捧着陶瓷马克杯，晨光温柔。", 1, "portrait", "young woman holding a ceramic mug near chest in soft morning window light smiling warmly", ["晨光", "半身"]),
            ("轻倚门框站立", "单肩轻靠洁净白色门框，双脚交叉自然松弛。", 1, "portrait", "young woman leaning one shoulder softly against clean white doorway with ankles crossed smiling, full body", ["门框", "全身"]),
            ("书桌托腮看镜", "坐在整洁原木书桌前，双手托腮俏皮看镜头。", 1, "portrait", "young woman seated at clean wooden desk resting chin in both palms smiling brightly at camera", ["书桌", "托腮"]),
            ("轻拢马尾抓拍", "双手抬起轻整理长发/发圈，展现自然松弛居家感。", 1, "portrait", "young woman lifting both hands naturally to tie her hair back while smiling casually in sunlit room", ["抓拍", "松弛"]),
            ("阳台照料绿植", "站在明亮绿植旁轻触叶片，侧头对镜头温柔微笑。", 1, "portrait", "young woman standing beside sunlit indoor potted plants gently touching a leaf looking at camera", ["绿植", "清新"]),
            ("沙发伸懒腰笑", "坐在沙发上高举双臂惬意伸展，充满周末慵懒感。", 1, "landscape", "young woman sitting on cream sofa lifting arms in a happy cozy stretch, full body", ["慵懒", "横拍"]),
            ("镜前整理衣领", "站在室内自然光下轻整针织衫衣领，微笑望向镜头。", 1, "portrait", "young woman standing in bright apartment softly adjusting knit cardigan collar smiling calmly, full body", ["穿搭", "全身"]),
            ("地毯侧撑托脸", "斜坐在地毯上单手撑地，另一手轻托下巴微笑。", 1, "landscape", "young woman seated casually on living room rug propping one hand on floor smiling warmly", ["地毯", "坐姿"]),
            ("靠墙盘腿比耶", "背靠奶油色墙面坐地盘腿，单手俏皮比耶。", 1, "portrait", "young woman sitting cross-legged against sunlit cream wall making a cute peace sign smiling", ["俏皮", "坐姿"]),
            ("双人居家沙发笑", "两人并排坐在沙发上怀抱抱枕开怀大笑。", 2, "landscape", "two young people sitting side by side on sunlit cream sofa holding cushions laughing happily", ["双人", "沙发", "横拍"]),
        ],
        limit=26,
    )

    # 8. 闺蜜合照 (+24)
    generate_scene_matrix(
        "bestie-hd", "闺蜜合照", ["闺蜜", "合照", "双人"],
        settings=[
            ("阳光广场", "a bright clean sunlit architectural plaza with cream stone walls, zero bystanders", "街拍"),
            ("清新街道", "an empty sunlit pastel city street with soft trees in background", "户外"),
            ("复古展厅", "a minimalist bright sunlit art gallery hallway with clean walls, empty", "室内"),
        ],
        poses=[
            ("并肩搭肩大笑", "两位好友并排站立互相搭肩，面向镜头开怀大笑。", 2, "portrait", "two East Asian young women best friends standing side by side with arms on each other's shoulders laughing at camera, full body", ["全身", "站姿"]),
            ("一前一后探头笑", "一前一后微错开站位，后方好友从肩侧探头比耶。", 2, "portrait", "two female friends standing staggered, the back friend peeking playfully over shoulder making a V-sign, both clearly visible", ["错落", "比耶"]),
            ("双人挽手大步走", "两人挽着手臂并肩迎面迈步，抓拍元气街拍感。", 2, "portrait", "two female best friends linking arms walking cheerfully toward camera in stride, full body", ["走路", "抓拍"]),
            ("双人侧身比心", "两人面对面微侧向镜头，伸手共同比出爱心。", 2, "portrait", "two female best friends standing slightly angled toward each other making a shared hand heart smiling, full body", ["比心", "全身"]),
            ("一蹲一站酷飒拍", "一人前排单膝轻蹲、一人后排叉腰站立，高级杂志感。", 2, "portrait", "two stylish female friends, one crouching casually in front and one standing behind with hand on hip smiling confidently, full body", ["高低错落", "杂志感"]),
            ("双人托腮贴脸笑", "两人并肩坐或站立靠拢，同时双手托腮甜美微笑。", 2, "landscape", "two female best friends leaning close side by side both resting cheeks in hands smiling sweetly", ["托腮", "横拍"]),
            ("双人背影回头笑", "两人手牵手向前走，同时转头向后看镜头大笑。", 2, "landscape", "two female best friends holding hands walking slightly away and turning heads back laughing at camera, full body", ["回眸", "横拍"]),
            ("三人阶梯站位笑", "三位闺蜜自然错落并排站立，各自挥手或比耶。", 3, "landscape", "three young women best friends standing side by side in lively staggered poses waving and smiling at camera, full body", ["三人", "合照", "横拍"]),
        ],
        limit=24,
    )

    # 9. 旅行打卡 (+16)
    generate_scene_matrix(
        "travel-hd", "旅行打卡", ["旅行", "旅游", "打卡"],
        settings=[
            ("山野公路", "a scenic sunlit mountain highway overlook with blue sky and distant green hills, empty road", "公路"),
            ("古镇石桥", "a sunlit quiet historic stone bridge and waterway town, zero tourists", "古镇"),
        ],
        poses=[
            ("展开双臂迎风", "站在开阔风景前张开双臂侧身微笑，展现自由旅拍感。", 1, "landscape", "young woman standing on scenic overlook opening arms wide to breeze smiling joyfully, full body", ["横拍", "全身"]),
            ("拖行李箱回眸", "单手扶着复古行李箱拉杆，侧身回头挥手出发感。", 1, "portrait", "young woman standing beside a vintage cream suitcase turning back waving happily, full body", ["行李箱", "全身"]),
            ("手举相机抓拍", "双手轻举复古小相机贴近脸侧，俏皮微笑看镜头。", 1, "portrait", "young woman holding a small vintage compact camera near cheek smiling cheerfully at camera", ["相机", "半身"]),
            ("背影指向远方", "面向远山或风景站立，抬起一只手指向远方留出大片天空。", 1, "landscape", "young woman standing three-quarter away pointing gently toward scenic horizon, full body", ["背影", "横拍"]),
            ("扶栏眺望微笑", "轻靠观景台栏杆，侧头迎光对镜头展现灿烂笑容。", 1, "portrait", "young woman leaning casually on scenic viewpoint railing smiling brightly toward camera, full body", ["观景台", "全身"]),
            ("轻跳打卡抓拍", "在空旷风景地标前轻松跃起，双手展开定格快乐。", 1, "landscape", "young woman doing a joyful mid-air jump with arms open against wide scenic sky, full body", ["活力", "横拍"]),
            ("坐石墩伸腿看景", "坐在路边石墩上，单手撑身后自然伸腿微笑。", 1, "portrait", "young woman seated on sunlit stone ledge with legs angled gracefully smiling warmly, full body", ["坐姿", "全身"]),
            ("双人旅拍并肩挥手", "两位旅伴并肩立于美景前同时举手向镜头打招呼。", 2, "landscape", "two young travelers standing side by side against scenic backdrop waving happily at camera, full body", ["双人", "合照", "横拍"]),
        ],
        limit=16,
    )

    # 10. 家庭亲子 (+14)
    generate_scene_matrix(
        "family-hd", "家庭亲子", ["家庭", "亲子", "温馨"],
        settings=[
            ("阳光草地", "a bright sunlit open green park meadow, clean uncluttered background", "草地"),
            ("明亮居家", "a warm sunlit cream minimalist living room, clean background", "居家"),
        ],
        poses=[
            ("母子牵手散步", "妈妈牵着小朋友的手迎面微笑走来，自然温馨。", 2, "portrait", "young East Asian mother and young child walking hand in hand toward camera smiling warmly, full body", ["双人", "全身"]),
            ("蹲身拥抱微笑", "家长单膝蹲下轻拥小朋友，两人脸贴近一起看镜头。", 2, "portrait", "young parent crouching down gently hugging young child with both smiling brightly at camera", ["双人", "拥抱"]),
            ("父子肩并肩比耶", "爸爸蹲在孩子身旁，两人同步比耶开怀大笑。", 2, "landscape", "young father kneeling beside young child both making cheerful V-signs laughing at camera", ["双人", "横拍"]),
            ("三口之家牵手站", "父母分立两侧牵着中间小朋友的手，全家灿烂微笑。", 3, "landscape", "happy family of three—parents holding young child's hands in the middle—standing smiling warmly, full body", ["三人", "全家福", "横拍"]),
            ("三口之家坐姿依偎", "一家三口并排坐下，孩子坐在中间大家头轻靠拢。", 3, "landscape", "happy family of three sitting closely side by side with child in center smiling warmly at camera", ["三人", "坐姿", "横拍"]),
            ("亲子背靠背搞怪", "家长和小朋友背靠背站立交叉手臂微笑，充满童趣。", 2, "portrait", "parent and young child standing playfully back-to-back smiling cheerfully at camera, full body", ["双人", "童趣"]),
            ("全家举手欢呼", "一家三口站成一排同时举手微笑，记录快乐瞬间。", 3, "landscape", "family of three standing together raising hands cheerfully smiling at camera, full body", ["三人", "全家福", "横拍"]),
        ],
        limit=14,
    )

    # 11. 中式国风 & 自拍特写 (+16: 8 中式 + 8 自拍特写)
    chinese_items = [
        ("园林持扇侧立", "身着新中式穿搭立于白墙黛瓦前，轻执团扇半遮肩侧微笑。", 1, "portrait", "young East Asian woman in elegant modern neo-Chinese outfit standing beside white courtyard wall holding round silk fan lightly near shoulder smiling calmly, full body", ["园林", "团扇", "全身"]),
        ("廊下回眸浅笑", "走在古风木廊中轻提裙摆回眸，姿态温婉端庄。", 1, "portrait", "woman in modern Chinese dress pausing along classical wooden garden corridor glancing back softly over shoulder, full body", ["长廊", "回眸", "全身"]),
        ("竹林执伞漫步", "手持油纸伞立于翠绿竹林小径，单手轻扶伞柄微笑。", 1, "portrait", "woman in neo-Chinese outfit holding a traditional paper umbrella standing in sunlit green bamboo grove smiling gently, full body", ["竹林", "油纸伞", "全身"]),
        ("月洞门倚靠站立", "轻倚中式园林月洞门框，双手自然交叠身前微笑。", 1, "portrait", "woman in modern Chinese attire leaning gently beside circular garden moon gate with hands clasped softly, full body", ["园林", "月洞门", "全身"]),
        ("石桥执扇望水", "立于古典小桥上轻执折扇，微侧身望向镜头浅笑。", 1, "portrait", "woman in elegant Chinese top and long skirt holding folding fan on sunlit classical stone bridge, full body", ["石桥", "折扇", "全身"]),
        ("茶室端坐品茗", "端坐中式木茶桌前双手轻捧茶盏，温润娴静。", 1, "landscape", "woman in neo-Chinese linen top seated gracefully at wooden tea table holding a porcelain teacup smiling softly", ["茶室", "坐姿", "横拍"]),
        ("红墙光影侧颜", "立于古韵红墙树影间，轻抬手触碰光影温柔微笑。", 1, "portrait", "woman in modern Chinese dress standing beside sunlit crimson temple wall with tree shadows raising one hand softly, full body", ["红墙", "光影", "全身"]),
        ("双人国风同框", "两位好友身着新中式穿搭在园林并肩执扇微笑。", 2, "portrait", "two young women in coordinated modern Chinese outfits standing side by side in sunlit garden holding fans smiling warmly, full body", ["双人", "闺蜜", "全身"]),
    ]
    add_group("chinese-hd", "中式国风", ["中式", "国风", "新中式"], chinese_items)

    selfie_items = [
        ("单手托腮甜笑", "近景半身自拍视角，单手轻托脸颊歪头甜美微笑。", 1, "portrait", "close-up upper-body natural daylight portrait of young East Asian woman resting cheek lightly on one palm tilting head with sweet smile, face and hands clearly visible", ["半身", "托腮"]),
        ("双手捧脸眨眼", "双手轻捧脸颊俏皮眨眼，元气韩系清透感。", 1, "portrait", "upper-body candid portrait of young woman cupping cheeks gently with both hands giving a playful wink and smile, bright soft daylight", ["半身", "俏皮"]),
        ("指尖点脸颊笑", "食指轻点脸颊酒窝位置，自然直视镜头浅笑。", 1, "portrait", "upper-body soft daylight portrait of young woman lightly touching cheek with index finger smiling warmly at camera", ["半身", "甜美"]),
        ("比耶贴眼角笑", "单手比耶轻靠眼角旁，清透自然微笑。", 1, "portrait", "upper-body natural portrait of young woman holding a cute V-sign near outer corner of eye smiling brightly", ["半身", "比耶"]),
        ("轻抚耳发侧颜", "单手轻拨耳畔碎发，展现干净精致下颌线。", 1, "portrait", "upper-body sunlit window portrait of young woman gently tucking hair behind ear looking warmly at camera", ["半身", "侧颜"]),
        ("双手比心近景", "双手在胸前比出小爱心，眉眼弯弯甜美自然。", 1, "portrait", "upper-body portrait of young woman making a sweet heart shape with both hands in front of chest smiling happily", ["半身", "比心"]),
        ("轻咬墨镜腿酷拍", "手持墨镜轻抵下巴附近，微挑眉展现灵动酷感。", 1, "portrait", "upper-body sunlit portrait of young woman holding stylish sunglasses lightly near chin with playful confident smile", ["半身", "墨镜"]),
        ("双人贴脸比耶自拍", "两位好友头靠拢看向镜头，各自俏皮比耶微笑。", 2, "portrait", "upper-body duo portrait of two young women best friends leaning heads close together both making playful V-signs smiling brightly", ["双人", "闺蜜", "半身"]),
    ]
    add_group("selfie-hd", "自拍特写", ["自拍", "特写", "近景"], selfie_items)

    assert len(specs) == 338, f"Expected 338 new specs, got {len(specs)}"
    return specs


def load_progress():
    if PROGRESS_FILE.exists():
        return json.loads(PROGRESS_FILE.read_text(encoding="utf-8"))
    return {"completed": {}, "failed": {}}


def save_progress(progress):
    PROGRESS_FILE.parent.mkdir(parents=True, exist_ok=True)
    PROGRESS_FILE.write_text(json.dumps(progress, ensure_ascii=False, indent=2), encoding="utf-8")


def ensure_backup():
    if BACKUP_DIR.exists():
        return
    BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    shutil.copy2(POSES_JSON, BACKUP_DIR / "Poses.json")
    print(f"Backed up Poses.json to {BACKUP_DIR}")


def ensure_prepare_binary():
    if PREPARE_BIN.exists():
        return
    subprocess.run(
        ["xcrun", "swiftc", str(ROOT / "Qushi/Pose.swift"), str(ROOT / "Scripts/PreparePoseBatch.swift"), "-o", str(PREPARE_BIN)],
        check=True,
    )


def call_arkcli_gen(prompt, profile, model, size, ref_image=None, out_dir=None):
    env = os.environ.copy()
    env["ARKCLI_NO_UPDATE_NOTIFIER"] = "1"
    env["ARKCLI_CALLER_TYPE"] = "ai_agent"
    env["ARKCLI_CALLER_NAME"] = "antigravity"
    env["ARKCLI_SKILL_NAME"] = "arkcli-gen"

    cmd = [
        "arkcli", "+gen",
        "--profile", profile,
        "--modality", "image",
        "--model", model,
        "--no-gallery",
        "--no-open",
        "--watermark=false",
        "--output-format", "jpeg",
        "--format", "json",
    ]
    if size:
        cmd += ["--size", size]
    if out_dir:
        cmd += ["--save-to", str(out_dir)]
    if ref_image:
        cmd += ["--inline-local", "--input", f"@{ref_image}"]
    cmd.append(prompt)

    res = None
    for net_try in range(3):
        res = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=180)
        if res.returncode == 0:
            break
        err_text = (res.stderr.strip() or res.stdout.strip())
        if "plan_agreement_status_unavailable" in err_text or "timeout" in err_text.lower() or "502" in err_text or "503" in err_text:
            time.sleep(2.5 * (net_try + 1))
            continue
        break
    if res.returncode != 0:
        raise RuntimeError(f"arkcli +gen failed ({res.returncode}): {res.stderr.strip() or res.stdout.strip()}")

    raw = res.stdout.strip()
    local_path = None
    try:
        data = json.loads(raw)
        if isinstance(data, dict):
            local_path = (
                data.get("local_path")
                or (data.get("data", {}) if isinstance(data.get("data"), dict) else {}).get("local_path")
            )
            if not local_path and isinstance(data.get("saved_files"), list) and data["saved_files"]:
                local_path = data["saved_files"][0]
            if not local_path and isinstance(data.get("outputs"), list) and data["outputs"]:
                local_path = data["outputs"][0].get("local_path")
            if not local_path and isinstance(data.get("files"), list) and data["files"]:
                local_path = data["files"][0]
    except Exception:
        pass
    if local_path and Path(local_path).exists():
        return Path(local_path)
    if out_dir:
        imgs = sorted(
            [p for p in Path(out_dir).iterdir() if p.suffix.lower() in (".jpg", ".jpeg", ".png", ".webp")],
            key=lambda p: p.stat().st_mtime,
            reverse=True,
        )
        if imgs:
            return imgs[0]
    raise RuntimeError(f"Could not find generated image in {out_dir}; stdout: {raw[:400]}")


def process_new_task(spec, args):
    pid = spec["id"]
    ppl = spec["people"]
    ppl_rule = "EXACTLY ONE person" if ppl == 1 else f"EXACTLY {ppl} people with clear separation"
    full_prompt = (
        f"Candid 35mm DSLR lifestyle portrait photograph. {spec['prompt_en']}. "
        f"{ppl_rule}, ZERO bystanders or background pedestrians, natural authentic East Asian subjects, "
        f"crisp focus, clean framing margins, head shoulders arms and hands clearly visible, "
        f"no text, no watermark, no border, no collage grid."
    )
    size = args.size_landscape if spec["orientation"] == "landscape" else args.size_portrait
    with tempfile.TemporaryDirectory(prefix=f"qushi-{pid}-") as tmp:
        last_err = ""
        for attempt in range(2):
            prompt = full_prompt if attempt == 0 else full_prompt + " Ensure full clear body visibility with generous margin around every person."
            try:
                img_path = call_arkcli_gen(prompt, args.profile, args.model, size, ref_image=None, out_dir=tmp)
                cmd = [
                    str(PREPARE_BIN), str(img_path), pid, spec["title"], spec["category"],
                    spec["direction"], str(ppl),
                    f"--tags={'、'.join(spec['tags'])}",
                    "--source=原创高清示范",
                    f"--max-px={args.max_px}",
                ]
                with JSON_LOCK:
                    res = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
                if res.returncode == 0:
                    return True, res.stdout.strip()
                last_err = res.stderr.strip()
            except Exception as e:
                last_err = str(e)
        return False, last_err


def process_upgrade_task(entry, args):
    pid = entry["id"]
    src_img = RESOURCES / entry["image"]
    if not src_img.exists():
        return False, f"missing source {src_img}"
    expected = len(entry.get("people", []))
    is_manual = bool(entry.get("referenceOnly"))
    cat = entry["category"]
    tags = entry.get("tags") or []
    if cat == "萌宠萌拍" or cat == "动物拼图" or "动物拼图" in tags:
        prompt = (
            "High-definition crisp photographic redraw preserving the exact composition, framing, subjects, "
            "and playful pose layout of the reference image. Remove all low-resolution compression noise, "
            "blur, UI icons, yellow crown badges, and download arrow overlays completely. Natural bright lighting, "
            "clean sharp edges, no watermark, no text."
        )
    else:
        ppl_hint = f"Preserve EXACTLY {expected} person(s)" if expected > 0 else "Preserve the exact number of people"
        prompt = (
            f"High-definition 35mm DSLR photograph faithfully redrawing the exact pose, body orientation, "
            f"hand gestures, head angle, framing, and scene atmosphere of the reference image ({cat}: {entry['title']}). "
            f"{ppl_hint} in the exact same positions with zero extra bystanders. Completely remove all low-res blur, "
            f"compression artifacts, yellow crown icons, download arrows, and UI overlays. Natural realistic skin and clothing, "
            f"no text, no watermark, no borders."
        )
    aspect = float(entry.get("aspect", 1.0))
    size = args.size_square if 0.88 <= aspect <= 1.12 else (args.size_landscape if aspect > 1.12 else args.size_portrait)

    with tempfile.TemporaryDirectory(prefix=f"qushi-up-{pid}-") as tmp:
        # Ensure reference image meets >=512px minimum dimension required by Seedream Img2Img
        from PIL import Image
        ref_input = Path(tmp) / "ref_upscaled.jpg"
        with Image.open(src_img) as im:
            im = im.convert("RGB")
            w, h = im.size
            if min(w, h) < 560:
                scale = 560.0 / min(w, h)
                im = im.resize((int(round(w * scale)), int(round(h * scale))), Image.Resampling.LANCZOS)
            im.save(ref_input, format="JPEG", quality=92)
        gen_dir = Path(tmp) / "out"
        gen_dir.mkdir()
        last_err = ""
        for attempt in range(2):
            try:
                img_path = call_arkcli_gen(prompt, args.profile, args.model, size, ref_image=ref_input, out_dir=gen_dir)
                cmd = [
                    str(PREPARE_BIN), str(img_path), pid, entry["title"], cat,
                    entry["direction"], str(expected),
                    f"--tags={'、'.join(entry.get('tags', [cat]))}",
                    "--source=高清重绘示范",
                    f"--max-px={args.max_px}",
                ]
                if entry.get("analysis") == "closeUp":
                    cmd.append("--analysis=closeUp")
                if is_manual or attempt == 1:
                    cmd.append("--allow-manual")
                with JSON_LOCK:
                    res = subprocess.run(cmd, cwd=str(ROOT), capture_output=True, text=True)
                if res.returncode == 0:
                    return True, res.stdout.strip()
                last_err = res.stderr.strip()
            except Exception as e:
                last_err = str(e)
        return False, last_err


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--mode", choices=["pilot", "expand", "upgrade", "all"], default="pilot")
    parser.add_argument("--profile", default="agent-plan_cn-beijing_personal")
    parser.add_argument("--model", default="doubao-seedream-5.0-flash")
    parser.add_argument("--size-portrait", default="1080x1440")
    parser.add_argument("--size-landscape", default="1440x1080")
    parser.add_argument("--size-square", default="1280x1280")
    parser.add_argument("--max-px", type=int, default=960)
    parser.add_argument("--concurrency", type=int, default=4)
    parser.add_argument("--limit", type=int, default=0)
    parser.add_argument("--dry-run-plan", action="store_true")
    args = parser.parse_args()

    catalog = json.loads(POSES_JSON.read_text(encoding="utf-8"))
    new_specs = build_new_pose_specs()
    low_entries = [e for e in catalog if str(e.get("source", "")).startswith("用户提供录屏")]
    existing_ids = {e["id"] for e in catalog}
    pending_new = [s for s in new_specs if s["id"] not in existing_ids]

    if args.dry_run_plan:
        print(f"Current catalog: {len(catalog)} poses ({len(catalog) - len(low_entries)} HD, {len(low_entries)} low-res)")
        print(f"Planned new HD poses: {len(new_specs)} (pending: {len(pending_new)}) -> Target total: {len(catalog) + len(pending_new)}")
        counts = Counter(s["category"] for s in new_specs)
        print("New poses by scene:")
        for cat, cnt in counts.most_common():
            print(f"  {cat}: +{cnt}")
        return 0

    if not args.model:
        print("ERROR: --model is required for real execution.", file=sys.stderr)
        return 2

    ensure_backup()
    ensure_prepare_binary()
    progress = load_progress()

    tasks = []
    if args.mode == "pilot":
        tasks.extend(("new", s) for s in pending_new[:10])
        tasks.extend(("upgrade", e) for e in low_entries if e["id"] not in progress["completed"])
        tasks = tasks[:10] + [t for t in tasks[10:] if t[0] == "upgrade"][:10]
    else:
        if args.mode in ("expand", "all"):
            tasks.extend(("new", s) for s in pending_new if s["id"] not in progress["completed"])
        if args.mode in ("upgrade", "all"):
            tasks.extend(("upgrade", e) for e in low_entries if e["id"] not in progress["completed"])
        if args.limit > 0:
            tasks = tasks[:args.limit]

    print(f"Starting mode={args.mode}, tasks={len(tasks)}, concurrency={args.concurrency}, model={args.model}")
    done_ok = 0
    done_fail = 0
    t_start = time.time()

    def run_one(item):
        kind, payload = item
        pid = payload["id"]
        if QUOTA_STOP.is_set():
            return kind, pid, False, "skipped_due_to_quota_stop"
        ok, msg = process_new_task(payload, args) if kind == "new" else process_upgrade_task(payload, args)
        if not ok and is_quota_error(msg):
            QUOTA_STOP.set()
        return kind, pid, ok, msg

    with ThreadPoolExecutor(max_workers=max(1, args.concurrency)) as pool:
        futures = [pool.submit(run_one, t) for t in tasks]
        for idx, fut in enumerate(as_completed(futures), start=1):
            kind, pid, ok, msg = fut.result()
            if ok:
                done_ok += 1
                progress["completed"][pid] = msg
                progress["failed"].pop(pid, None)
            elif msg != "skipped_due_to_quota_stop":
                done_fail += 1
                progress["failed"][pid] = msg
            if idx % 10 == 0 or idx == len(tasks) or QUOTA_STOP.is_set():
                save_progress(progress)
                elapsed = time.time() - t_start
                print(f"[{idx}/{len(tasks)}] ok={done_ok} fail={done_fail} elapsed={elapsed:.1f}s | last={pid}: {'OK' if ok else 'FAIL'} {msg[:90]}", flush=True)
            if QUOTA_STOP.is_set():
                for pending in futures:
                    pending.cancel()
                print("STOPPED EARLY: Quota limit reached; progress saved for resume.", flush=True)
                break

    save_progress(progress)
    print(f"Finished: ok={done_ok}, fail={done_fail}, total_completed={len(progress['completed'])}")
    return 0 if done_fail == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
