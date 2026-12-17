import assert from 'node:assert/strict';
import { mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';
import { attachmentMarkdown } from '../../packages/contracts/dist/chat-attachment.js';
import { preparePromptInput } from '../../packages/execution/dist/prompt-input.js';

test('preparePromptInput gates image resource links on imageResourceLinks capability', async (t) => {
  const workspace = await mkdtemp(join(tmpdir(), 'hh-prompt-input-'));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const attachmentDir = join(workspace, '.hh-attachments', 'a1');
  await mkdir(attachmentDir, { recursive: true });
  const pngFile = join(attachmentDir, 'shot.png');
  await writeFile(pngFile, Buffer.from('89504e470d0a1a0a', 'hex'));

  const instruction =
    'Check image\n\n' + attachmentMarkdown({ path: pngFile, name: 'shot.png', kind: 'image' });

  const baseInfo = {
    name: 'custom-acp',
    version: '1.0',
    availability: 'ready',
    capabilities: {
      events: true,
      interrupt: true,
      steer: false,
      nativeApprovals: 'run',
      tools: true,
      systemPrompt: true,
      resume: true,
      resourceLinks: true,
      imageInput: false,
      imageResourceLinks: false,
    },
  };

  const rejected = await preparePromptInput(instruction, workspace, baseInfo);
  assert.deepEqual(rejected, { kind: 'rejected', failureReason: 'image_input_unsupported' });

  const accepted = await preparePromptInput(instruction, workspace, {
    ...baseInfo,
    capabilities: { ...baseInfo.capabilities, imageResourceLinks: true },
  });
  assert.equal(accepted.kind, 'blocks');
  assert.equal(accepted.blocks[1]?.type, 'resource_link');
  assert.equal(accepted.blocks[1]?.mimeType, 'image/png');
});

test('only attachments in this turn become blocks, leaving the surrounding prompt intact', async (t) => {
  const workspace = await mkdtemp(join(tmpdir(), 'hh-current-input-'));
  t.after(() => rm(workspace, { recursive: true, force: true }));
  const directory = join(workspace, '.hh-attachments', 'current');
  await mkdir(directory, { recursive: true });
  const path = join(directory, 'shot.png');
  const bytes = Buffer.from('89504e470d0a1a0a', 'hex');
  await writeFile(path, bytes);
  await writeFile(join(directory, 'notes.md'), 'Notes');
  const image = attachmentMarkdown({ path, name: 'shot.png', kind: 'image' });
  const file = attachmentMarkdown({
    path: join(directory, 'notes.md'),
    name: 'notes.md',
    kind: 'file',
  });
  const prefix = `📷 old turn\n${image}\n${file}\n\n`;
  const held = `Notes\n${file}`;
  const current = `Check again\n${image}`;
  const suffix = `\n\n<system-reminder>\n${image}\n</system-reminder>`;
  const instruction = prefix + held + '\n\n' + current + suffix;
  const info = { capabilities: { resourceLinks: true, imageInput: true } };
  const ranges = [
    { start: prefix.length, length: held.length },
    { start: prefix.length + held.length + 2, length: current.length },
  ];
  const prepared = await preparePromptInput(instruction, workspace, info, ranges);
  assert.equal(prepared.kind, 'blocks');
  assert.deepEqual(
    prepared.blocks.map((b) => b.type),
    ['text', 'resource_link', 'image'],
  );
  assert.equal(prepared.blocks[0].text, prefix + 'Notes\n\nCheck again' + suffix);
  assert.equal(prepared.blocks[1].name, 'notes.md');
  assert.equal(prepared.blocks[2].data, bytes.toString('base64'));

  await rm(path);
  assert.deepEqual(await preparePromptInput(instruction, workspace, info, ranges), {
    kind: 'rejected',
    failureReason: 'image_input_unsupported',
  });
  // Recovery prompts carry no user input, even when they quote the original upload.
  assert.deepEqual(
    await preparePromptInput(instruction, workspace, info, [{ start: 0, length: 0 }]),
    {
      kind: 'plain',
    },
  );
});
