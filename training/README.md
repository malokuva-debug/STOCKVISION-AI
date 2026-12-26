# Training the default dataset

Done on a PC or on Google Colab. The app and the recorder box only use the result.

**Google Colab (free graphics card, nothing to install):**
https://colab.research.google.com/github/malokuva-debug/STOCKVISION-AI/blob/main/training/Gastro_Smart_Colab.ipynb

**PC** with Python 3.10 or newer; a graphics card makes it quick:

    git clone https://github.com/malokuva-debug/STOCKVISION-AI.git && cd STOCKVISION-AI
    pip install -r training/requirements.txt
    python training/train.py "C:/Pictures/GastroDataset" --new

Windows with an NVIDIA card: install torch as shown on pytorch.org first, otherwise only the processor is used.

## The pictures

    GastroDataset/
      Coca-Cola 220ml/
        Coca-Cola.png     the product image in the app, .png or .jpg
        names.txt         other names, one per line (optional)
        full/             20 pictures, as it is served
        half/             10
        empty/            10, as it comes back

`plot`, `gjysmë` and `bosh` work as folder names too. HEIC of the iPhone works.

* From the height and side of the counter camera, 1 to 2 metres away, label visible, only this product.
* Other light, other place, another bottle, turned a little, every few pictures. Twenty pictures of one moment are worth one.
* No people. Only own pictures, or pictures whose licence allows commercial use.

## What comes out

* `dataset/network.onnx`: the trained network, about 13 MB. Only when it is better than the general one of the box.
* `dataset/result.json`: how well each product is recognised, always on pictures the network did not learn with. **Below 93% no venue gets it.**
* `dataset/products`: the checked pictures, cut to the product.
* `gastro-dataset.zip`: all three. Unpacked over the source code (or step 4 of the notebook), then *Actions > Deploy to Supabase*. Every recorder box loads the new network by itself.

Drinks a venue adds in the app are not trained here: its recorder box learns them from the pictures taken with the phone, also with the new network.
