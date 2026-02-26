# How to Generate the Audio Overview in Google NotebookLM

## Step-by-Step Instructions

### 1. Open NotebookLM
Go to https://notebooklm.google.com and sign in with your Google account.

### 2. Create a New Notebook
Click "New Notebook" and give it a name like "Agentic AI - RBC Presentation".

### 3. Upload the Source Document
Click "Add source" and upload the file `notebooklm-source.md` (or copy-paste its contents as a new source). This is the briefing document specifically structured for NotebookLM - it covers the full presentation content in a format optimized for the AI hosts.

### 4. Open the Studio Panel
On the right side of the screen, find the "Studio" panel (formerly called "Audio Overview").

### 5. Select Format: Deep Dive
Choose **Deep Dive** - this produces two AI hosts having a natural conversation about your material. This is the podcast-style format with two voices.

### 6. Paste Custom Instructions
In the "Customize" text box, paste the following instructions:

---

**CUSTOM INSTRUCTIONS TO PASTE:**

```
Target audience: Senior business executives at a major Canadian bank's commercial client banking division. They have minimal familiarity with agentic AI specifically.

Tone: Professional, confident, and engaging. This should sound like two informed colleagues having a strategic conversation, not a casual podcast. Avoid excessive banter, jokes, or filler. Be substantive throughout.

Structure the conversation as follows:

1. Start with the personal story about discovering Claude Code through a Coursera course - the $30 skeptic who ended up building a dozen applications. This is the hook. Make it vivid and relatable for executives who haven't tried these tools.

2. Explain the three waves of AI (rule-based chatbots, generative AI, agentic AI) in a way that makes clear why agentic AI is fundamentally different. The key message: this is not a better chatbot, it's a supervised workforce.

3. Discuss why commercial banking is uniquely positioned for agentic AI - the workflow complexity, system fragmentation, and the massive perception gap between banks and their clients. Use the specific statistics from the source.

4. Cover the first-mover opportunity - no major bank has deployed this yet. Use the RFP example to make the competitive advantage concrete.

5. End with the leadership imperative: this is not a technology project, it is a leadership capability. Executives need to experience the state-of-the-art tools themselves, outside the corporate firewall.

Key message to reinforce throughout: Agentic AI has crossed the threshold from useful tool to a superpower that fundamentally changes how we manage knowledge - and success depends on learning to lead, direct, and supervise it.

Keep total length around 10-12 minutes. Do not add information beyond what is in the source document.
```

---

### 7. Set Length
Select **Default** (~10-12 minutes) or **Shorter** (~5-7 minutes) depending on your preference.

### 8. Generate
Click "Generate" and wait 1-3 minutes for the audio to be created.

### 9. Review and Iterate
Listen to the generated audio. If you want to adjust:
- Modify the custom instructions (e.g., "spend more time on the personal story" or "shorten the statistics section")
- Regenerate (free tier allows 3 per day)

### 10. Download
Download the audio file (WAV format). Convert to MP3 using any free online converter if needed for easier sharing.

---

## Alternative Formats to Try

| Format | Use Case | Duration |
|--------|----------|----------|
| **Deep Dive** (recommended) | Two hosts discussing - most engaging for sharing with colleagues | ~10-12 min |
| **Brief** | Quick executive summary - good as a pre-meeting primer | ~2 min |
| **Debate** | Two hosts taking different perspectives on whether banks should invest now vs wait | ~10 min |
| **Lecture** | Single narrator walking through the content - more formal/presentation-like | ~10-15 min |

## Tips

- The audio is grounded entirely in your uploaded source - the AI hosts won't invent facts
- If the output feels too casual, add "Maintain a professional, executive briefing tone throughout" to instructions
- You can upload additional sources alongside the main document (e.g., the original research report from agentic-bank/research/) for richer discussion
- The Deep Dive format naturally creates the kind of back-and-forth that makes complex topics accessible
