"""python compare.py <video> <video>: compares two videos frame by frame, to see whether a change made a difference."""
import re
import subprocess
import sys

done = subprocess.run(
    ['ffmpeg', '-hide_banner', '-i', sys.argv[1], '-i', sys.argv[2], '-lavfi',
     '[0:v]fps=60[a];[1:v]fps=60[b];[a][b]psnr=stats_file=-', '-f', 'null', '-'], capture_output=True, text=True)
likeness = [99.0 if value == 'inf' else float(value) for value in re.findall(r'psnr_avg:(\S+)', done.stdout)]
if not likeness:
    sys.exit(done.stderr[-600:])
different = [(round(index / 60, 2), value) for index, value in enumerate(likeness) if value < 38]
print(f'{len(likeness)} frames, average likeness {sum(likeness) / len(likeness):.1f} dB, lowest {min(likeness)}')
print(f'{len(different)} are different (below 38):', different[:12])
