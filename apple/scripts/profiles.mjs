import { createPrivateKey, sign } from 'node:crypto'
import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'

const [keyFile, keyId, issuer, serial, ...names] = process.argv.slice(2)
if (names.length === 0) throw new Error('usage: node apple/scripts/profiles.mjs <path of the .p8> <key id> <issuer id> <serial number of the certificate> <bundle id>...')

const KIND = 'MAC_APP_DIRECT'
const FOLDER = join(homedir(), 'Library/Developer/Xcode/UserData/Provisioning Profiles')

const encode = (value) => Buffer.from(JSON.stringify(value)).toString('base64url')
const now = Math.floor(Date.now() / 1000)
const claims = `${encode({ alg: 'ES256', kid: keyId, typ: 'JWT' })}.${encode({ iss: issuer, iat: now, exp: now + 600, aud: 'appstoreconnect-v1' })}`
const key = createPrivateKey(await readFile(keyFile))
const token = `${claims}.${sign('sha256', Buffer.from(claims), { key, dsaEncoding: 'ieee-p1363' }).toString('base64url')}`

const ask = async (place, body) => {
    const answer = await fetch(`https://api.appstoreconnect.apple.com/v1/${place}`, {
        method: body ? 'POST' : 'GET',
        headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
        body: body && JSON.stringify(body),
    })
    const told = await answer.json()
    if (!answer.ok) throw new Error(`App Store Connect ${answer.status}: ${told.errors?.map((error) => error.detail).join(' ')}`)
    return told.data
}

const plain = (number) => number.toUpperCase().replace(/^0+/, '')
const certificate = (await ask('certificates?limit=200')).find((one) => plain(one.attributes.serialNumber) === plain(serial))
if (certificate === undefined) throw new Error('The account does not have the certificate of the .p12')
const apps = await ask('bundleIds?limit=200')
const profiles = await ask(`profiles?filter[profileType]=${KIND}&filter[profileState]=ACTIVE&limit=200`)

await mkdir(FOLDER, { recursive: true })
for (const name of names) {
    const app = apps.find((one) => one.attributes.identifier === name)
    if (app === undefined) throw new Error(`The account does not have the app id ${name}`)
    /** The name carries the certificate, so a new certificate gets a new profile and the old one is left alone. */
    const title = `${name} Developer ID ${certificate.id}`
    const profile =
        profiles.find((one) => one.attributes.name.startsWith(title)) ??
        (await ask('profiles', {
            data: {
                type: 'profiles',
                attributes: { name: `${title} ${now}`, profileType: KIND },
                relationships: {
                    bundleId: { data: { type: 'bundleIds', id: app.id } },
                    certificates: { data: [{ type: 'certificates', id: certificate.id }] },
                },
            },
        }))
    await writeFile(join(FOLDER, `${profile.attributes.uuid}.provisionprofile`), Buffer.from(profile.attributes.profileContent, 'base64'))
    console.log(`${name} ${profile.attributes.uuid}`)
}
