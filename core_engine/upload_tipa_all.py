import subprocess, requests, os

tipa_path = r'e:\XoaInfo\delinfo_releases\DelInfo_Universal_v5.4.tipa'
with open(tipa_path, 'rb') as f:
    tipa_bytes = f.read()

# Upload directly to GitHub Release (Không bắn vào iPhone nữa)
out = subprocess.run(['gh', 'auth', 'token'], capture_output=True, text=True)
token = out.stdout.strip()
headers = {'Authorization': f'token {token}', 'Accept': 'application/vnd.github.v3+json'}

r = requests.get('https://api.github.com/repos/DungAnh1301/iproxy/releases/tags/v5.4', headers=headers)
rel_data = r.json()
# Delete old asset if exists
for asset in rel_data.get('assets', []):
    if asset['name'] == 'DelInfo.tipa':
        aid = asset['id']
        requests.delete(f'https://api.github.com/repos/DungAnh1301/iproxy/releases/assets/{aid}', headers=headers)
        print(f'Deleted old GitHub asset {aid}')

upload_url = rel_data['upload_url'].split('{')[0]
upload_headers = {'Authorization': f'token {token}', 'Content-Type': 'application/octet-stream'}
r_up = requests.post(f'{upload_url}?name=DelInfo.tipa', headers=upload_headers, data=tipa_bytes)
print(f'GitHub upload status: {r_up.status_code}')
print('Download link:', r_up.json().get('browser_download_url'))
