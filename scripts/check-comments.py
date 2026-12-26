import os
import re
import subprocess
import sys
import tokenize
from pathlib import Path


def scanner(strings, markers):
    return re.compile(strings + "|(?P<comment>" + markers + ")", re.MULTILINE)


double = r'"(?:\\.|[^"\\\n])*"'
quoted = double + r"|'(?:\\.|[^'\\\n])*'"
swift = scanner(r'(#+)"""[\s\S]*?"""\1|(#+)"[^\n]*?"\2|"""[\s\S]*?"""|' + double, r'//|/\*')
javascript = scanner(quoted + r'|`(?:\\.|[^`\\])*`', r'//|/\*')
css = scanner(quoted, r'/\*')
shell = scanner(quoted, r'(?<!\S)#')
markup = re.compile(r'(?P<comment><!--)')
ignore = re.compile(r'^(?P<comment>#)', re.MULTILINE)
rules = {
    'swift': swift, 'js': javascript, 'css': css, 'html': markup, 'plist': markup,
    'sh': shell, 'zsh': shell, 'bash': shell, 'gitignore': ignore, 'md': markup, 'markdown': markup,
    'toml': shell, 'yaml': shell, 'yml': shell, 'json': javascript, 'resolved': javascript,
    'lock': javascript,
}


def sections(kind, text):
    yield rules[kind], text, 0
    if kind == 'html':
        for match in re.finditer(r'<(script|style)\b[^>]*>(.*?)</\1>', text, re.I | re.S):
            yield javascript if match[1].lower() == 'script' else css, match[2], match.start(2)
    if kind in ('md', 'markdown'):
        for match in re.finditer(r'^(?:```(?:markdown|md)\n|\A)---\n(.*?)^---$', text, re.M | re.S):
            yield shell, match[1], match.start(1)
        for match in re.finditer(r'^[ \t]*```(\w*)[ \t]*\n(.*?)^[ \t]*```', text, re.M | re.S):
            if not match[1]:
                yield shell, match[2], match.start(2)
            elif match[1] in rules:
                yield rules[match[1]], match[2], match.start(2)


def first_comment(path):
    kind = path.suffix[1:] or path.name.lstrip('.')
    if kind == 'py':
        with path.open('rb') as source:
            for token in tokenize.tokenize(source.readline):
                if token.type == tokenize.COMMENT and not (token.start == (1, 0) and token.string.startswith('#!')):
                    return token.start[0]
    if kind not in rules:
        return
    text = path.read_text(encoding='utf-8')
    if path == Path('Package.swift'):
        text = re.sub(r'\A// swift-tools-version: \d+\.\d+(?:\.\d+)?[ \t]*(?=\n)', '', text)
    if kind in ('sh', 'zsh', 'bash'):
        text = re.sub(r'\A#![^\n]*', '', text)
    for pattern, section, offset in sections(kind, text):
        for match in pattern.finditer(section):
            if match.lastgroup == 'comment':
                return 1 + text.count('\n', 0, offset + match.start())


def project_files():
    if Path('.git').exists():
        files = subprocess.check_output(['git', 'ls-files', '-z', '--cached', '--others', '--exclude-standard'])
        for name in files.split(b'\0'):
            if name:
                yield Path(os.fsdecode(name))
    else:
        yield from Path('.').iterdir()
        for directory in ('Sources', 'Tests', 'Resources', 'docs', 'scripts'):
            yield from Path(directory).rglob('*')


os.chdir(Path(__file__).resolve().parents[1])
failed = False
for path in project_files():
    if not path.is_symlink() and path.is_file():
        line = first_comment(path)
        if line:
            print(f'{path}:{line}: error: Comments are not allowed.', file=sys.stderr)
            failed = True
sys.exit(failed)
