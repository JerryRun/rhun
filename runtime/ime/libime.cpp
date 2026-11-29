#include "libime.h"

#include <fcitx-utils/unixfd.h>
#include <libime/core/userlanguagemodel.h>
#include <libime/pinyin/pinyincontext.h>
#include <libime/pinyin/pinyindictionary.h>
#include <libime/pinyin/pinyinime.h>

#include <algorithm>
#include <cstdio>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <string>
#include <sys/file.h>
#include <unistd.h>

namespace fs = std::filesystem;
using namespace libime;

static_assert(offsetof(rhun_pinyin_update, preedit) == 0);
static_assert(offsetof(rhun_pinyin_update, preedit_length) == 8);
static_assert(offsetof(rhun_pinyin_update, rows) == 16);
static_assert(offsetof(rhun_pinyin_update, rows_length) == 24);
static_assert(offsetof(rhun_pinyin_update, commit) == 32);
static_assert(offsetof(rhun_pinyin_update, commit_length) == 40);
static_assert(offsetof(rhun_pinyin_update, selected) == 48);
static_assert(sizeof(rhun_pinyin_update) == 56);

namespace {
constexpr size_t pageSize = 7;
constexpr size_t maxInput = 64;
constexpr unsigned int shift = 1;
constexpr unsigned int shortcutModifiers = 4 | 8 | 64;
constexpr unsigned int backspace = 0xff08, tab = 0xff09, enter = 0xff0d;
constexpr unsigned int escape = 0xff1b, home = 0xff50, left = 0xff51;
constexpr unsigned int up = 0xff52, right = 0xff53, down = 0xff54;
constexpr unsigned int pageUp = 0xff55, pageDown = 0xff56, end = 0xff57;
constexpr unsigned int keypadEnter = 0xff8d, del = 0xffff;

void report(const std::exception &error) {
    std::fprintf(stderr, "rhun Pinyin: %s\n", error.what());
}

struct ModelPaths {
    fs::path dictionary;
    fs::path model;
};

ModelPaths findModels(const fs::path &executable) {
    const auto bin = executable.parent_path();
    for (const auto &root : {bin / "../share/rhun/ime", bin / "rhun-runtime/ime",
                             bin / "ime-runtime"}) {
        if (fs::is_regular_file(root / "sc.dict") && fs::is_regular_file(root / "zh_CN.lm")) {
            return {root / "sc.dict", root / "zh_CN.lm"};
        }
        // Earlier installs shipped these same data files inside the Fcitx runtime.
        const auto dict = root / "usr/share/libime/sc.dict";
        const auto model = root / "usr/lib/x86_64-linux-gnu/libime/zh_CN.lm";
        if (fs::is_regular_file(dict) && fs::is_regular_file(model)) {
            return {dict, model};
        }
    }
    throw std::runtime_error("the Chinese Pinyin dictionary or model is missing");
}

void saveFile(const fs::path &path, const auto &writer) {
    std::string temporary = path.string() + ".tmp-XXXXXX";
    const int fd = mkstemp(temporary.data());
    if (fd < 0) {
        throw std::runtime_error("cannot create " + temporary);
    }
    close(fd);
    try {
        std::ofstream out(temporary, std::ios::binary);
        out.exceptions(std::ios::badbit | std::ios::failbit);
        writer(out);
        out.close();
        fs::rename(temporary, path);
    } catch (...) {
        unlink(temporary.c_str());
        throw;
    }
}
} // namespace

struct rhun_pinyin {
    rhun_pinyin(const ModelPaths &models, const fs::path &config)
        : userData(config / "ime/data/fcitx5/pinyin"),
          ime(std::make_unique<PinyinDictionary>(),
              std::make_unique<UserLanguageModel>(models.model.c_str())), context(&ime) {
        ime.dict()->load(PinyinDictionary::SystemDict, models.dictionary.c_str(),
                         PinyinDictFormat::Binary);
        ime.setNBest(2);
        ime.setFuzzyFlags({PinyinFuzzyFlag::Inner, PinyinFuzzyFlag::CommonTypo});
        loadUserData();
    }

    void loadUserData() {
        try {
            std::ifstream dictionary(userData / "user.dict", std::ios::binary);
            if (dictionary) {
                ime.dict()->load(PinyinDictionary::UserDict, dictionary, PinyinDictFormat::Binary);
            }
        } catch (const std::exception &error) {
            report(error);
        }
        try {
            std::ifstream history(userData / "user.history", std::ios::binary);
            if (history) {
                ime.model()->load(history);
            }
        } catch (const std::exception &error) {
            report(error);
        }
    }

    void learn() {
        try {
            fs::create_directories(userData);
            auto lock = fcitx::UnixFD::own(open((userData / ".rhun-lock").c_str(),
                                               O_CREAT | O_CLOEXEC | O_RDWR, 0600));
            if (!lock.isValid() || flock(lock.fd(), LOCK_EX) != 0) {
                throw std::runtime_error("cannot lock the Pinyin user dictionary");
            }
            // Merge each selection with the latest data from other rhun windows.
            loadUserData();
            context.learn();
            saveFile(userData / "user.dict", [this](std::ostream &out) {
                ime.dict()->save(PinyinDictionary::UserDict, out, PinyinDictFormat::Binary);
            });
            saveFile(userData / "user.history", [this](std::ostream &out) {
                ime.model()->save(out);
            });
        } catch (const std::exception &error) {
            report(error);
        }
    }

    void reset() {
        context.clear();
        selected = 0;
        preedit.clear();
        rows.clear();
        commit.clear();
    }

    size_t page() const { return selected / pageSize * pageSize; }

    void redraw() {
        preedit = context.preedit();
        rows.clear();
        const auto &choices = context.candidates();
        const auto first = page();
        const auto last = std::min(first + pageSize, choices.size());
        for (auto i = first; i < last; ++i) {
            if (i != first) {
                rows += '\n';
            }
            rows += static_cast<char>('1' + i - first);
            rows += ' ';
            rows += choices[i].toString();
        }
        if (!rows.empty() && choices.size() > pageSize) {
            rows += "\nPgUp / PgDn";
        }
    }

    bool select(size_t candidate) {
        if (candidate >= context.candidates().size()) {
            return false;
        }
        context.select(candidate);
        selected = 0;
        if (context.selected()) {
            commit = context.selectedSentence();
            learn();
            context.clear();
        }
        redraw();
        return true;
    }

    bool key(unsigned int key, unsigned int mods) {
        if (mods & shortcutModifiers) {
            return false;
        }
        commit.clear();
        const auto size = context.size();
        const auto cursor = context.cursor();
        if (key >= 'a' && key <= 'z') {
            const char letter = key;
            if (size < maxInput) {
                context.type(&letter, 1);
            }
        } else if (size && key == '\'') {
            if (size < maxInput) {
                context.type("'");
            }
        } else if (size && key == escape) {
            reset();
            return true;
        } else if (size && (key == enter || key == keypadEnter)) {
            commit = context.userInput();
            context.clear();
        } else if (size && key == backspace) {
            if (cursor > context.selectedLength()) {
                context.erase(cursor - 1, cursor);
            } else {
                context.cancel();
            }
        } else if (size && key == del) {
            if (cursor < size) {
                context.erase(cursor, cursor + 1);
            }
        } else if (size && (key == left || key == right || key == home || key == end)) {
            if (key == left && cursor > context.selectedLength()) {
                context.setCursor(cursor - 1);
            } else if (key == right && cursor < size) {
                context.setCursor(cursor + 1);
            } else if (key == home) {
                context.setCursor(context.selectedLength());
            } else if (key == end) {
                context.setCursor(size);
            }
        } else {
            const auto count = context.candidates().size();
            if (count && key == ' ') {
                return select(selected);
            }
            if (count && key >= '1' && key < '1' + pageSize) {
                return select(page() + key - '1');
            }
            if (count && (key == pageUp || key == up || key == '-' ||
                          key == pageDown || key == down || key == '=' || key == tab)) {
                const size_t first = page();
                if (key == tab) {
                    selected = mods & shift ? (selected + count - 1) % count : (selected + 1) % count;
                } else if (key == pageUp || key == up || key == '-') {
                    selected = first >= pageSize ? first - pageSize : first;
                } else if (first + pageSize < count) {
                    selected = first + pageSize;
                }
                redraw();
                return true;
            }
            const char *punc = punctuation(key);
            if (!punc) {
                return false;
            }
            if (size) {
                commit = context.sentence();
                if (commit.empty()) {
                    commit = context.userInput();
                }
                context.clear();
            }
            commit += punc;
        }
        selected = 0;
        redraw();
        return true;
    }

    const char *punctuation(unsigned int key) {
        switch (key) {
        case ',': return "，";
        case '.': return "。";
        case '?': return "？";
        case '!': return "！";
        case ':': return "：";
        case ';': return "；";
        case '(': return "（";
        case ')': return "）";
        case '<': return "《";
        case '>': return "》";
        case '[': return "【";
        case ']': return "】";
        case '\\': return "、";
        case '^': return "……";
        case '_': return "——";
        case '"': doubleQuote = !doubleQuote; return doubleQuote ? "“" : "”";
        case '\'': singleQuote = !singleQuote; return singleQuote ? "‘" : "’";
        default: return nullptr;
        }
    }

    fs::path userData;
    PinyinIME ime;
    PinyinContext context;
    std::string preedit;
    std::string rows;
    std::string commit;
    size_t selected = 0;
    bool doubleQuote = false;
    bool singleQuote = false;
};

extern "C" rhun_pinyin *rhun_pinyin_open(const char *executable, const char *config) {
    try {
        return new rhun_pinyin(findModels(executable), config);
    } catch (const std::exception &error) {
        report(error);
        return nullptr;
    }
}

extern "C" void rhun_pinyin_close(rhun_pinyin *engine) { delete engine; }
extern "C" void rhun_pinyin_reset(rhun_pinyin *engine) { engine->reset(); }

extern "C" int rhun_pinyin_key(rhun_pinyin *engine, unsigned int key, unsigned int mods) {
    try {
        return engine->key(key, mods);
    } catch (const std::exception &error) {
        report(error);
        engine->reset();
        return 1;
    }
}

extern "C" int rhun_pinyin_select(rhun_pinyin *engine, unsigned int row) {
    try {
        return row < pageSize && engine->select(engine->page() + row);
    } catch (const std::exception &error) {
        report(error);
        engine->reset();
        return 1;
    }
}

extern "C" void rhun_pinyin_view(const rhun_pinyin *engine, rhun_pinyin_update *update) {
    *update = {engine->preedit.data(), engine->preedit.size(),
               engine->rows.data(), engine->rows.size(),
               engine->commit.data(), engine->commit.size(),
               static_cast<unsigned int>(engine->selected % pageSize)};
}
